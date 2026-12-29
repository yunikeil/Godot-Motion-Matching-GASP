// Matrix and angle operations used by the local UE Skew Warp function.
namespace gasp_cmc {
struct FMatrix {
    FVector axes[3];
    void SetIdentity() { axes[0]={1,0,0}; axes[1]={0,1,0}; axes[2]={0,0,1}; }
    void SetAxis(int index,FVector axis) { axes[index]=axis; }
    FVector TransformVector(FVector v) const { return axes[0]*v.X+axes[1]*v.Y+axes[2]*v.Z; }
    FVector InverseTransformVector(FVector v) const {
        return {v.Dot(axes[0]),v.Dot(axes[1]),v.Dot(axes[2])};
    }
    FMatrix operator*(const FMatrix &next) const {
        return {{next.TransformVector(axes[0]),next.TransformVector(axes[1]),next.TransformVector(axes[2])}};
    }
};

struct FRotationMatrix {
    static FMatrix MakeFromXZ(FVector x,FVector z) {
        x=x.GetSafeNormal();
        z=z.GetSafeNormal();
        if (fabs(fabs(x.Dot(z))-1)<=UE_KINDA_SMALL_NUMBER)
            z=fabs(x.Z)<1-UE_KINDA_SMALL_NUMBER ? FVector(0,0,1) : FVector(1,0,0);
        const FVector y=(z^x).GetSafeNormal();
        return {{x,y,x^y}};
    }
};

struct FRotator {
    static float NormalizeAxis(float angle) {
        angle=fmodf(angle,360.f);
        if (angle<0) angle+=360.f;
        if (angle>180.f) angle-=360.f;
        return angle;
    }
};

struct URootMotionModifier_SkewWarp {
    static FVector WarpTranslation(const FTransform &,const FVector &,const FVector &,const FVector &);
};

#include "trajectory_skew_warp_source.h"
#include "trajectory_skew_rotation_source.h"

void *skew_names[7]{};
void skew_warp(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt argc,
               GDExtensionVariantPtr result,GDExtensionCallError *error) {
    constexpr auto kind=GDEXTENSION_VARIANT_TYPE_VECTOR3;
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    GodotVector warped{};
    error->error=GDEXTENSION_CALL_OK;
    if (argc==3 && type(args[0])==kind && type(args[1])==kind && type(args[2])==kind) {
        auto vec=[&](int i) { return to_ue(*static_cast<GodotVector *>(internal_value(args[i],kind))); };
        warped=to_godot(URootMotionModifier_SkewWarp::WarpTranslation(FTransform::Identity,vec(0),vec(1),vec(2)));
    }
    from_type(kind)(result,&warped);
}

struct GodotVector4 { float x,y,z,w; };

void skew_warp_rotation(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt argc,
                        GDExtensionVariantPtr result,GDExtensionCallError *error) {
    constexpr auto kind=GDEXTENSION_VARIANT_TYPE_QUATERNION;
    constexpr auto timing=GDEXTENSION_VARIANT_TYPE_VECTOR4;
    constexpr auto number=GDEXTENSION_VARIANT_TYPE_FLOAT;
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    GodotVector4 warped{0,0,0,1};
    error->error=GDEXTENSION_CALL_OK;
    if (argc==5 && type(args[0])==kind && type(args[1])==kind && type(args[2])==kind &&
        type(args[3])==timing && type(args[4])==number) {
        auto quaternion=[&](int i) {
            const auto v=*static_cast<GodotVector4 *>(internal_value(args[i],kind));
            return from_godot_quaternion(v.x,v.y,v.z,v.w);
        };
        const auto v=*static_cast<GodotVector4 *>(internal_value(args[3],timing));
        const auto time_multiplier=*static_cast<double *>(internal_value(args[4],number));
        const auto q=WarpRotationSlerp(FTransform(quaternion(0)),quaternion(1),quaternion(2),
            v.x,v.z,v.y,v.w,float(time_multiplier));
        warped={float(-q.y),float(-q.z),float(q.x),float(q.w)};
    }
    from_type(kind)(result,&warped);
}

void register_skew_warp(GDExtensionInterfaceGetProcAddress api,GDExtensionClassLibraryPtr library,void *klass) {
    auto make=get_api<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars");
    const char *names[]={"skew_warp_translation","delta","total","target","skew_warp_rotation","timing","time_multiplier"};
    for (int i=0;i<7;++i) make(&skew_names[i],names[i],0);
    constexpr auto kind=GDEXTENSION_VARIANT_TYPE_VECTOR3;
    void *empty=nullptr;
    GDExtensionPropertyInfo arguments[5]={{kind,&skew_names[1],&keys[3],0,&empty,6},
        {kind,&skew_names[2],&keys[3],0,&empty,6},{kind,&skew_names[3],&keys[3],0,&empty,6}};
    GDExtensionPropertyInfo output{kind,&keys[3],&keys[3],0,&empty,6};
    GDExtensionClassMethodArgumentMetadata metadata[5]{};
    GDExtensionClassMethodInfo method{};
    method.name=&skew_names[0];
    method.call_func=skew_warp;
    method.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value=1;
    method.return_value_info=&output;
    method.argument_count=3;
    method.arguments_info=arguments;
    method.arguments_metadata=metadata;
    auto register_method=get_api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(
        "classdb_register_extension_class_method");
    register_method(library,klass,&method);
    constexpr auto quaternion=GDEXTENSION_VARIANT_TYPE_QUATERNION;
    for (int i=0;i<3;++i) arguments[i].type=quaternion;
    arguments[3]={GDEXTENSION_VARIANT_TYPE_VECTOR4,&skew_names[5],&keys[3],0,&empty,6};
    arguments[4]={GDEXTENSION_VARIANT_TYPE_FLOAT,&skew_names[6],&keys[3],0,&empty,6};
    output.type=quaternion;
    method.name=&skew_names[4];
    method.call_func=skew_warp_rotation;
    method.argument_count=5;
    register_method(library,klass,&method);
}

void unregister_skew_warp() {
    auto release=get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &name : skew_names) release(&name);
}
}
