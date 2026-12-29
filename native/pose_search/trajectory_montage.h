// ABI adapter for the locally extracted UE montage trajectory loop.
namespace gasp_cmc {
struct FTransform {
    static const FTransform Identity;
    FQuat rotation;
    FVector position;
    FTransform(FQuat q={}, FVector p={}):rotation(q),position(p) {}
    FTransform operator*(const FTransform &parent) const {
        return {parent.rotation*rotation,parent.rotation*position+parent.position};
    }
    FTransform Inverse() const {
        const FQuat q=rotation.Inverse();
        return {q,q*(-position)};
    }
    FVector GetLocation() const { return position; }
    void SetLocation(FVector p) { position=p; }
    FQuat GetRotation() const { return rotation; }
};

const FTransform FTransform::Identity{};

struct GodotTransform {
    GodotVector rows[3];
    GodotVector origin;
};

GodotVector godot_direction(FVector v) { return {float(v.Y),float(v.Z),float(-v.X)}; }

GodotTransform to_godot(const FTransform &t) {
    auto x=godot_direction(t.rotation*FVector(0,1,0));
    auto y=godot_direction(t.rotation*FVector(0,0,1));
    auto z=godot_direction(t.rotation*FVector(-1,0,0));
    return {{{x.x,y.x,z.x},{x.y,y.y,z.y},{x.z,y.z,z.z}},to_godot(t.position)};
}

FQuat from_godot_quaternion(double x,double y,double z,double w) {
    return {z,-x,-y,w};
}

FTransform to_ue(const GodotTransform &t) {
    // Decompose a rigid Godot rotation matrix, including half-turns.
    const auto &r=t.rows;
    const double trace=r[0].x+r[1].y+r[2].z;
    double x,y,z,w;
    if (trace>0) {
        const double s=sqrt(trace+1)*2;
        w=s*.25; x=(r[2].y-r[1].z)/s; y=(r[0].z-r[2].x)/s; z=(r[1].x-r[0].y)/s;
    } else if (r[0].x>r[1].y && r[0].x>r[2].z) {
        const double s=sqrt(1+r[0].x-r[1].y-r[2].z)*2;
        w=(r[2].y-r[1].z)/s; x=s*.25; y=(r[0].y+r[1].x)/s; z=(r[0].z+r[2].x)/s;
    } else if (r[1].y>r[2].z) {
        const double s=sqrt(1+r[1].y-r[0].x-r[2].z)*2;
        w=(r[0].z-r[2].x)/s; x=(r[0].y+r[1].x)/s; y=s*.25; z=(r[1].z+r[2].y)/s;
    } else {
        const double s=sqrt(1+r[2].z-r[0].x-r[1].y)*2;
        w=(r[1].x-r[0].y)/s; x=(r[0].z+r[2].x)/s; y=(r[1].z+r[2].y)/s; z=s*.25;
    }
    const double length=sqrt(x*x+y*y+z*z+w*w);
    return {from_godot_quaternion(x/length,y/length,z/length,w/length),to_ue(t.origin)};
}

struct FDeltaTimeRecord {};
struct FAnimExtractContext {
    FAnimExtractContext(double,bool,FDeltaTimeRecord,bool) {}
};

struct MontageQueries {
    GDExtensionConstVariantPtr root, warp;
    bool valid=true;

    FTransform invoke(GDExtensionConstVariantPtr method,const GDExtensionConstVariantPtr *args,int count) {
        if (!valid) return {};
        VariantBuffer result;
        GDExtensionCallError error{};
        get_api<GDExtensionInterfaceVariantCall>("variant_call")(
            const_cast<void *>(method),&keys[4],args,count,&result,&error);
        constexpr auto transform=GDEXTENSION_VARIANT_TYPE_TRANSFORM3D;
        valid=error.error==GDEXTENSION_CALL_OK &&
            get_api<GDExtensionInterfaceVariantGetType>("variant_get_type")(&result)==transform;
        FTransform motion;
        if (valid) motion=to_ue(*static_cast<GodotTransform *>(internal_value(&result,transform)));
        destroy_variant(result);
        return motion;
    }
};

struct UAnimMontage {
    MontageQueries &queries;
    FTransform ExtractRootMotionFromTrackRange(float start,float end,const FAnimExtractContext &) const {
        double from=start,to=end;
        VariantBuffer a,b;
        auto number=from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
        number(&a,&from);
        number(&b,&to);
        const GDExtensionConstVariantPtr args[]={&a,&b};
        const auto motion=queries.invoke(queries.root,args,2);
        destroy_variant(b);
        destroy_variant(a);
        return motion;
    }
};

struct FAnimMontageInstance {
    float position;
    const UAnimMontage *Montage;
    float GetPosition() const { return position; }
};

struct UMotionWarpingMontageTrajectoryAdapter {
    MontageQueries &queries;
    FTransform actor;
    FTransform base;
    FVector visual;

    FVector GetVisualRootLocation() const { return visual; }
    FQuat GetBaseVisualRotationOffset() const { return base.rotation; }
    FVector GetBaseVisualTranslationOffset() const { return base.position; }
    void SetCurrentTransform(FTransform t) { actor=t; }
    void SetVisualRootLocation(FVector p) { visual=p; }

    FTransform WarpLocalRootMotionOnMontageTrajectory(const FTransform &raw,float seconds,float start,float end) {
        VariantBuffer delta,dt,a,b,transform,root;
        auto raw_delta=to_godot(raw), actor_transform=to_godot(actor);
        auto visual_root=to_godot(visual);
        double step=seconds,from=start,to=end;
        auto transform_ctor=from_type(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D);
        auto number=from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
        transform_ctor(&delta,&raw_delta);
        transform_ctor(&transform,&actor_transform);
        number(&dt,&step);
        number(&a,&from);
        number(&b,&to);
        from_type(GDEXTENSION_VARIANT_TYPE_VECTOR3)(&root,&visual_root);
        const GDExtensionConstVariantPtr args[]={&delta,&dt,&a,&b,&transform,&root};
        const auto motion=queries.invoke(queries.warp,args,6);
        for (auto *v : {&delta,&dt,&a,&b,&transform,&root}) destroy_variant(*v);
        return motion;
    }
};

struct UMotionWarpingComponent {
    struct Modifiers {
        bool enabled;
        bool IsEmpty() const { return !enabled; }
    };
    UMotionWarpingMontageTrajectoryAdapter adapter;
    bool predicting=false;

    Modifiers GetModifiers() const { return {true}; }
    void BeginTrajectoryPredictions(const FAnimMontageInstance *) { predicting=true; }
    void EndTrajectoryPredictions() { predicting=false; }
    bool IsPredictingTrajectory() const { return predicting; }
    UMotionWarpingMontageTrajectoryAdapter *GetOwnerAdapter() { return &adapter; }
};

// The engine resolves a motion-warping component from its object tree. Godot
// supplies the adapter directly, so the object-tree fallback always has no owner.
struct UAnimInstance { const UObject *GetOwningActor() const { return nullptr; } };
struct UActorComponent { const UObject *GetOwner() const { return nullptr; } };
template<class T> const T *Cast(const UObject *) { return nullptr; }
template<class T> T *CastChecked(T *adapter) { return adapter; }
#include "trajectory_montage_source.h"

constexpr auto packed_numbers=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT64_ARRAY;
constexpr auto callable=GDEXTENSION_VARIANT_TYPE_CALLABLE;
void *montage_names[5]{};

int64_t array_size(GDExtensionConstVariantPtr v) {
    VariantBuffer result;
    GDExtensionCallError error{};
    get_api<GDExtensionInterfaceVariantCall>("variant_call")(const_cast<void *>(v),&keys[5],nullptr,0,&result,&error);
    const auto length=error.error==GDEXTENSION_CALL_OK
        ? *static_cast<int64_t *>(internal_value(&result,GDEXTENSION_VARIANT_TYPE_INT)) : -1;
    destroy_variant(result);
    return length;
}

void predict_montage(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt argc,
                     GDExtensionVariantPtr result,GDExtensionCallError *error) {
    TypeBuffer empty;
    get_api<GDExtensionInterfaceVariantGetPtrConstructor>("variant_get_ptr_constructor")(packed_numbers,0)(&empty,nullptr);
    from_type(packed_numbers)(result,&empty);
    get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(packed_numbers)(&empty);
    error->error=GDEXTENSION_CALL_OK;
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    if (argc!=4 || type(args[0])!=packed_numbers || type(args[1])!=callable ||
        type(args[2])!=callable || type(args[3])!=packed_numbers || array_size(args[0])!=25) return;

    const auto adapter_size=array_size(args[3]);
    if (adapter_size!=0 && adapter_size!=10) return;
    const bool warping=adapter_size==10;
    auto index=get_api<GDExtensionInterfacePackedFloat64ArrayOperatorIndexConst>("packed_float64_array_operator_index_const");
    const double *v=index(internal_value(args[0],packed_numbers),0);
    const double *a=warping ? index(internal_value(args[3],packed_numbers),0) : nullptr;
    auto vec=[](const double *from) { return FVector{-from[2]*100.,from[0]*100.,from[1]*100.}; };
    const FQuat base_rotation=warping ? from_godot_quaternion(a[6],a[7],a[8],a[9]) : FQuat{};
    FPoseSearchTrajectoryData data;
    FPoseSearchTrajectoryData::FDerived derived{vec(v+1),vec(v+4),vec(v+7),FQuat(-v[10])*base_rotation,base_rotation,
        float(v[12]),float(v[13]*100.),float(v[14]),float(v[15]*100.),float(-v[11]*57.29577951308232),v[16]==0.,v[17]!=0.};

    MontageQueries queries{args[1],args[2]};
    const UAnimMontage montage{queries};
    const FAnimMontageInstance instance{float(v[23]),&montage};
    const FTransform start{derived.Facing,derived.Position};
    const FTransform base{base_rotation,warping ? vec(a+3) : FVector{}};
    UMotionWarpingComponent component{{queries,base.Inverse()*start,base,warping ? vec(a) : derived.Position}};
    FTransformTrajectory trajectory;
    trajectory.Samples.count=sample_count;
    UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateMontage(nullptr,&instance,trajectory,data,derived,
        {0,.1f},float(v[0]),warping,v[24]!=0.,warping ? &component : nullptr);
    if (!queries.valid) return;

    int64_t result_length=2+sample_count*5;
    VariantBuffer length,resized;
    from_type(GDEXTENSION_VARIANT_TYPE_INT)(&length,&result_length);
    const GDExtensionConstVariantPtr resize_args[]={&length};
    get_api<GDExtensionInterfaceVariantCall>("variant_call")(result,&keys[6],resize_args,1,&resized,error);
    destroy_variant(resized);
    destroy_variant(length);
    if (error->error!=GDEXTENSION_CALL_OK) return;

    auto out=get_api<GDExtensionInterfacePackedFloat64ArrayOperatorIndex>("packed_float64_array_operator_index")(
        internal_value(result,packed_numbers),0);
    out[0]=out[1]=0;
    for (int i=0;i<sample_count;++i) {
        const auto &s=trajectory.Samples[i];
        const auto p=to_godot(s.Position);
        double *record=out+2+5*i;
        record[0]=s.TimeInSeconds;
        record[1]=p.x;
        record[2]=p.y;
        record[3]=p.z;
        record[4]=-(s.Facing*base_rotation.Inverse()).get_yaw();
    }
}

void register_trajectory_montage(GDExtensionInterfaceGetProcAddress api,GDExtensionClassLibraryPtr library,void *klass) {
    auto make=get_api<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars");
    const char *names[]={"montage_prediction","state","root_query","warp_query","adapter"};
    for (int i=0;i<5;++i) make(&montage_names[i],names[i],0);
    void *empty=nullptr;
    GDExtensionPropertyInfo arguments[]={{packed_numbers,&montage_names[1],&keys[3],0,&empty,6},
        {callable,&montage_names[2],&keys[3],0,&empty,6},{callable,&montage_names[3],&keys[3],0,&empty,6},
        {packed_numbers,&montage_names[4],&keys[3],0,&empty,6}};
    GDExtensionPropertyInfo output{packed_numbers,&keys[3],&keys[3],0,&empty,6};
    GDExtensionClassMethodArgumentMetadata metadata[4]{};
    GDExtensionClassMethodInfo method{};
    method.name=&montage_names[0];
    method.call_func=predict_montage;
    method.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value=1;
    method.return_value_info=&output;
    method.argument_count=4;
    method.arguments_info=arguments;
    method.arguments_metadata=metadata;
    reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(
        api("classdb_register_extension_class_method"))(library,klass,&method);
}

void unregister_trajectory_montage() {
    auto release=get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &name : montage_names) release(&name);
}
}
