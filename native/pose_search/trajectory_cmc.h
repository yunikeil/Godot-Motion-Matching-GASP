// ABI and math adapter for the locally generated CMC trajectory functions.
namespace gasp_cmc {
using int32 = int32_t;
struct FVector {
    double X=0, Y=0, Z=0;
    FVector() = default;
    FVector(double x,double y,double z):X(x),Y(y),Z(z){}
    FVector operator-() const { return {-X,-Y,-Z}; }
    static const FVector ZeroVector, UpVector;
    FVector operator+(FVector v) const { return {X+v.X,Y+v.Y,Z+v.Z}; }
    FVector operator-(FVector v) const { return {X-v.X,Y-v.Y,Z-v.Z}; }
    FVector operator*(double s) const { return {X*s,Y*s,Z*s}; }
    FVector operator/(double s) const { return *this*(1./s); }
    void operator+=(FVector v) { *this=*this+v; }
    void operator*=(double s) { *this=*this*s; }
    double Dot(FVector v) const { return X*v.X+Y*v.Y+Z*v.Z; }
    static double DotProduct(FVector a,FVector b) { return a.Dot(b); }
    FVector operator^(FVector v) const { return {Y*v.Z-Z*v.Y,Z*v.X-X*v.Z,X*v.Y-Y*v.X}; }
    void Normalize() { if (SizeSquared()>1.e-8) *this=GetUnsafeNormal(); }
    double operator|(FVector v) const { return Dot(v); }
    double SizeSquared() const { return Dot(*this); }
    double Length() const { return sqrt(SizeSquared()); }
    double Size() const { return Length(); }
    bool IsZero() const { return X==0 && Y==0 && Z==0; }
    bool IsNearlyZero() const { return fabs(X)<=1.e-4 && fabs(Y)<=1.e-4 && fabs(Z)<=1.e-4; }
    FVector GetUnsafeNormal() const { return *this/Length(); }
    FVector GetSafeNormal() const { return SizeSquared()<1.e-8 ? ZeroVector : GetUnsafeNormal(); }
    FVector GetClampedToMaxSize(double cap) const {
        return cap<1.e-4 ? ZeroVector : (SizeSquared()>cap*cap ? GetUnsafeNormal()*cap : *this);
    }
    FVector ProjectOnTo(FVector v) const { return v * (Dot(v)/v.SizeSquared()); }
    void ToDirectionAndLength(FVector &dir, float &len) const {
        len=float(Length());
        dir=len>0 ? *this/len : ZeroVector;
    }
    struct FQuat ToOrientationQuat() const;
};
const FVector FVector::ZeroVector{}, FVector::UpVector{0,0,1};
FVector operator*(double s, FVector v) { return v*s; }

// Unreal quaternion components in the trajectory coordinate system.
struct FQuat {
    double x=0, y=0, z=0, w=1;
    FQuat() = default;
    FQuat(double yaw):z(sin(yaw*.5)),w(cos(yaw*.5)) {}
    FQuat(double x,double y,double z,double w):x(x),y(y),z(z),w(w) {}
    static const FQuat Identity;
    static FQuat MakeFromEuler(FVector e) { return {e.Z*0.017453292519943295}; }
    double get_yaw() const { return atan2(2*(w*z+x*y),1-2*(y*y+z*z)); }
    FVector GetAxisX() const { return *this*FVector(1,0,0); }
    FVector GetAxisY() const { return *this*FVector(0,1,0); }
    FVector GetAxisZ() const { return *this*FVector(0,0,1); }
    bool Equals(FQuat q, double tolerance=1.e-4) const {
        return (fabs(x-q.x)<=tolerance && fabs(y-q.y)<=tolerance &&
                fabs(z-q.z)<=tolerance && fabs(w-q.w)<=tolerance) ||
               (fabs(x+q.x)<=tolerance && fabs(y+q.y)<=tolerance &&
                fabs(z+q.z)<=tolerance && fabs(w+q.w)<=tolerance);
    }
    static FQuat Slerp(FQuat a,FQuat b,double alpha) {
        const double raw=a.x*b.x+a.y*b.y+a.z*b.z+a.w*b.w;
        const double sign=raw>=0. ? 1. : -1.;
        const double cosine=raw*sign;
        double scale_a=1.-alpha, scale_b=alpha*sign;
        if (cosine<.9999) {
            const double angle=acos(cosine), sine=sin(angle);
            scale_a=sin(scale_a*angle)/sine;
            scale_b=sin(scale_b*angle)/sine;
        }
        const FQuat q(scale_a*a.x+scale_b*b.x,scale_a*a.y+scale_b*b.y,
                     scale_a*a.z+scale_b*b.z,scale_a*a.w+scale_b*b.w);
        const double length=sqrt(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w);
        return {q.x/length,q.y/length,q.z/length,q.w/length};
    }
    FQuat Inverse() const { return {-x,-y,-z,w}; }
    FQuat operator*(FQuat q) const {
        return {w*q.x+x*q.w+y*q.z-z*q.y, w*q.y-x*q.z+y*q.w+z*q.x,
                w*q.z+x*q.y-y*q.x+z*q.w, w*q.w-x*q.x-y*q.y-z*q.z};
    }
    FVector operator*(FVector v) const {
        const FVector t{2*(y*v.Z-z*v.Y),2*(z*v.X-x*v.Z),2*(x*v.Y-y*v.X)};
        return v+t*w+FVector{y*t.Z-z*t.Y,z*t.X-x*t.Z,x*t.Y-y*t.X};
    }
    FVector RotateVector(FVector v) const { return *this*v; }
};
const FQuat FQuat::Identity{};
FQuat FVector::ToOrientationQuat() const { return {atan2(Y,X)}; }

struct FMath {
    static float Min(float a, float b) { return a<b ? a : b; }
    static float Clamp(float v, float a, float b) { return v<a ? a : v>b ? b : v; }
    static double Acos(double x) { return acos(fmin(1.,fmax(-1.,x))); }
    static double Tan(double x) { return tan(x); }
    static float RadiansToDegrees(float x) { return x*57.29577951308232f; }
    static float DegreesToRadians(float x) { return x*0.017453292519943295f; }
    static double Abs(double x) { return fabs(x); }
    static float Abs(float x) { return fabsf(x); }
    static float Sqrt(float x) { return sqrtf(x); }
    static float Square(float x) { return x*x; }
    static double Sign(double x) { return x>=0.? 1. : -1.; }
    static bool IsNearlyZero(float x) { return fabsf(x)<=1.e-8f; }
    static FVector Lerp(FVector a,FVector b,float t) { return a+(b-a)*t; }
    static FQuat QInterpConstantTo(FQuat a, FQuat b, float dt, float speed) {
        if (speed<=0.) return b;
        const double delta=remainder(b.get_yaw()-a.get_yaw(), 6.283185307179586);
        return {FQuat(fmax(-dt*speed,fmin(dt*speed,delta)))*a};
    }
};
constexpr float UE_KINDA_SMALL_NUMBER=1.e-4f, KINDA_SMALL_NUMBER=UE_KINDA_SMALL_NUMBER;
struct FRuntimeFloatCurve {
    const FRuntimeFloatCurve *GetRichCurveConst() const { return this; }
    float Eval(float from) const { return from; }
};
template<class Item> struct TArray {
    Item data[17]{};
    int count=0;
    Item &operator[](int i) { return data[i]; }
    const Item &operator[](int i) const { return data[i]; }
    int Num() const { return count; }
    const Item &Last() const { return data[count-1]; }
};
struct FTransformTrajectorySample {
    FVector Position;
    FQuat Facing;
    float TimeInSeconds=0;
};
struct FTransformTrajectory {
    TArray<FTransformTrajectorySample> Samples;
    FTransformTrajectorySample GetSampleAtTime(float) const { return Samples[0]; }
};
struct FPoseSearchTrajectoryData {
    struct FSampling { int NumHistorySamples; float SecondsPerPredictionSample; };
    struct FDerived {
        FVector Position, Velocity, Acceleration;
        FQuat Facing, MeshCompRelativeRotation;
        float Friction, BrakingDeceleration, BrakingSubStepTime, MaxSpeed, ControllerYawRate;
        bool bStepGroundPrediction,bOrientRotationToMovement;
    };
    float BendVelocityTowardsAcceleration=0, RotateTowardsMovementSpeed=0;
    bool bUseSpeedRemappingCurve=false,bUseAccelerationRemappingCurve=false;
    FRuntimeFloatCurve SpeedRemappingCurve,AccelerationRemappingCurve;
    FVector StepCharacterMovementGroundPrediction(float, const FVector &, const FVector &, const FDerived &) const;
};

struct FPlane {
    FVector origin,normal;
    FPlane(FVector p,FVector n):origin(p),normal(n){}
    static FVector PointPlaneProject(FVector p,FPlane plane) {
        return p-plane.normal*((p-plane.origin).Dot(plane.normal));
    }
};
struct FHitResult { FVector ImpactPoint, Normal; };
struct FLinearColor {};
using ETraceTypeQuery=int;
struct EDrawDebugTrace { using Type=int; };
struct AActor {
    template<class T> T *FindComponentByClass() const { return nullptr; }
};
struct UObject { GDExtensionConstVariantPtr query; };
struct FPoseSearchTrajectory_WorldCollisionResults { float TimeToLand=0,LandSpeed=0; };
struct UKismetMathLibrary {
    static FVector FindClosestPointOnLine(FVector p,FVector a,FVector dir) { return a+(p-a).ProjectOnTo(dir); }
};
struct UKismetSystemLibrary {
    static bool LineTraceSingle(const UObject *ctx,FVector from,FVector to,ETraceTypeQuery,bool,
        const TArray<AActor*> &,EDrawDebugTrace::Type,FHitResult &hit,bool,FLinearColor,FLinearColor,float);
};
struct FAnimMontageInstance;
struct UMotionWarpingComponent;
struct UPoseSearchTrajectoryLibrary {
    static void UpdatePrediction_SimulateMontage(const UObject *,const FAnimMontageInstance *,
        FTransformTrajectory &,const FPoseSearchTrajectoryData &,const FPoseSearchTrajectoryData::FDerived &,
        const FPoseSearchTrajectoryData::FSampling &,float,bool,bool,UMotionWarpingComponent *);
    static FVector RemapVectorMagnitudeWithCurve(const FVector &,bool,const FRuntimeFloatCurve &);
    static void UpdatePrediction_SimulateCharacterMovementInit(FTransformTrajectory &, FVector &, FVector &,
        FVector &, FQuat &, const FPoseSearchTrajectoryData &, const FPoseSearchTrajectoryData::FDerived &);
    static void UpdatePrediction_SimulateCharacterMovementStep(FTransformTrajectory &,FVector &,FVector &,
        FVector &,FQuat &,const FPoseSearchTrajectoryData &,const FPoseSearchTrajectoryData::FDerived &,
        const FPoseSearchTrajectoryData::FSampling &,float &);
    static void UpdatePrediction_SimulateCharacterMovement(FTransformTrajectory &,const FPoseSearchTrajectoryData &,
        const FPoseSearchTrajectoryData::FDerived &,const FPoseSearchTrajectoryData::FSampling &,float);
    static void HandleTransformTrajectoryWorldCollisionsWithGravity(const UObject *,const FTransformTrajectory &,
        FVector,bool,FVector,float,FTransformTrajectory &,FPoseSearchTrajectory_WorldCollisionResults &,
        ETraceTypeQuery,bool,const TArray<AActor*> &,EDrawDebugTrace::Type,bool,float,FLinearColor,FLinearColor,float);
};
#define UE_DEPRECATED(...)
#include "trajectory_cmc_constants.h"
struct UCharacterMovementComponent {
    static constexpr float MIN_TICK_TIME=GASP_CMC_MIN_TICK_TIME, BRAKE_TO_STOP_VELOCITY=GASP_CMC_BRAKE_TO_STOP_VELOCITY;
};
#include "trajectory_cmc_source.h"
#undef UE_DEPRECATED
#undef GASP_CMC_MIN_TICK_TIME
#undef GASP_CMC_BRAKE_TO_STOP_VELOCITY

struct GodotVector { float x,y,z; };
FVector to_ue(GodotVector v) { return {-v.z*100.,v.x*100.,v.y*100.}; }
GodotVector to_godot(FVector v) { return {float(v.Y*.01),float(v.Z*.01),float(-v.X*.01)}; }

struct VariantBuffer { alignas(16) unsigned char storage[64]; };
struct TypeBuffer { alignas(16) unsigned char storage[64]; };
GDExtensionInterfaceGetProcAddress godot;
void *keys[10]{};

template<class T> T get_api(const char *id) { return reinterpret_cast<T>(godot(id)); }
auto from_type(GDExtensionVariantType type) {
    return get_api<GDExtensionInterfaceGetVariantFromTypeConstructor>("get_variant_from_type_constructor")(type);
}
void *internal_value(GDExtensionConstVariantPtr v,GDExtensionVariantType type) {
    return get_api<GDExtensionInterfaceGetVariantGetInternalPtrFunc>("variant_get_ptr_internal_getter")(type)(const_cast<void *>(v));
}
void destroy_variant(VariantBuffer &v) {
    get_api<GDExtensionInterfaceVariantDestroy>("variant_destroy")(&v);
}

bool UKismetSystemLibrary::LineTraceSingle(const UObject *ctx,FVector from,FVector to,ETraceTypeQuery,bool,
    const TArray<AActor*> &,EDrawDebugTrace::Type,FHitResult &hit,bool,FLinearColor,FLinearColor,float) {
    if (!ctx->query) return false;
    auto vector_ctor=from_type(GDEXTENSION_VARIANT_TYPE_VECTOR3);
    VariantBuffer begin,end,result;
    auto a=to_godot(from), b=to_godot(to);
    vector_ctor(&begin,&a);
    vector_ctor(&end,&b);
    const GDExtensionConstVariantPtr params[]={&begin,&end};
    GDExtensionCallError error{};
    get_api<GDExtensionInterfaceVariantCall>("variant_call")(const_cast<void *>(ctx->query),&keys[4],params,2,&result,&error);
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type")(&result);
    double floor=-INFINITY;
    if (error.error==GDEXTENSION_CALL_OK && type==GDEXTENSION_VARIANT_TYPE_FLOAT)
        floor=*static_cast<double *>(internal_value(&result,GDEXTENSION_VARIANT_TYPE_FLOAT));
    destroy_variant(result);
    destroy_variant(end);
    destroy_variant(begin);
    if (!isfinite(floor)) return false;
    hit.ImpactPoint={to.X,to.Y,floor*100.};
    hit.Normal=FVector::UpVector;
    return true;
}

constexpr int sample_count=16;
constexpr int state_size=23;
void predict(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt argc,
             GDExtensionVariantPtr result,GDExtensionCallError *error) {
    auto kind=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT64_ARRAY;
    auto ctor=get_api<GDExtensionInterfaceVariantGetPtrConstructor>("variant_get_ptr_constructor")(kind,0);
    auto destructor=get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(kind);
    TypeBuffer empty;
    ctor(&empty,nullptr);
    from_type(kind)(result,&empty);
    destructor(&empty);
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    if (argc!=2 || type(args[0])!=kind || type(args[1])!=GDEXTENSION_VARIANT_TYPE_CALLABLE) return;

    VariantBuffer size;
    auto call=get_api<GDExtensionInterfaceVariantCall>("variant_call");
    call(const_cast<void *>(args[0]),&keys[5],nullptr,0,&size,error);
    const auto length=*static_cast<int64_t *>(internal_value(&size,GDEXTENSION_VARIANT_TYPE_INT));
    destroy_variant(size);
    if (length!=state_size) return;
    auto index=get_api<GDExtensionInterfacePackedFloat64ArrayOperatorIndexConst>("packed_float64_array_operator_index_const");
    const double *v=index(internal_value(args[0],kind),0);
    auto vec=[&](int i) { return FVector{-v[i+2]*100.,v[i]*100.,v[i+1]*100.}; };
    FPoseSearchTrajectoryData data;
    FPoseSearchTrajectoryData::FDerived derived{vec(1),vec(4),vec(7),{-v[10]-1.5707963267948966},{-1.5707963267948966},
        float(v[12]),float(v[13]*100.),float(v[14]),float(v[15]*100.),float(-v[11]*57.29577951308232),v[16]==0.,v[17]!=0.};
    FTransformTrajectory generated,adjusted;
    generated.Samples.count=sample_count;
    UPoseSearchTrajectoryLibrary::UpdatePrediction_SimulateCharacterMovement(generated,data,derived,{0,.1f},float(v[0]));

    // Collision processing reads t=0 from the history immediately before the first prediction.
    FTransformTrajectory with_history;
    with_history.Samples.count=sample_count+1;
    with_history.Samples[0].Position=vec(19);
    for (int i=0;i<sample_count;++i) with_history.Samples[i+1]=generated.Samples[i];
    FPoseSearchTrajectory_WorldCollisionResults collision;
    const UObject context{v[22] ? args[1] : nullptr};
    UPoseSearchTrajectoryLibrary::HandleTransformTrajectoryWorldCollisionsWithGravity(&context,with_history,
        derived.Velocity,true,{0,0,-v[18]*100.},.01f,adjusted,collision,0,false,{},0,true,150.f,{},{},0.f);

    int64_t result_length=2+sample_count*5;
    VariantBuffer resize_to,resize_result;
    from_type(GDEXTENSION_VARIANT_TYPE_INT)(&resize_to,&result_length);
    const GDExtensionConstVariantPtr resize_args[]={&resize_to};
    call(result,&keys[6],resize_args,1,&resize_result,error);
    destroy_variant(resize_result);
    destroy_variant(resize_to);
    if (error->error!=GDEXTENSION_CALL_OK) return;
    auto out=get_api<GDExtensionInterfacePackedFloat64ArrayOperatorIndex>("packed_float64_array_operator_index")(
        internal_value(result,kind),0);
    out[0]=collision.TimeToLand;
    out[1]=collision.LandSpeed*.01;
    for (int i=0;i<sample_count;++i) {
        const auto &s=adjusted.Samples[i+1];
        const auto p=to_godot(s.Position);
        double *record=out+2+5*i;
        record[0]=s.TimeInSeconds;
        record[1]=p.x;
        record[2]=p.y;
        record[3]=p.z;
        record[4]=-(s.Facing.get_yaw()+1.5707963267948966);
    }
}

void project_to_floor(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt argc,
                      GDExtensionVariantPtr result,GDExtensionCallError *error) {
    constexpr auto positions_type=GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
    constexpr auto times_type=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY;
    const auto type=get_api<GDExtensionInterfaceVariantGetType>("variant_get_type");
    if (argc!=3 || type(args[0])!=positions_type || type(args[1])!=times_type ||
        type(args[2])!=GDEXTENSION_VARIANT_TYPE_CALLABLE) {
        get_api<GDExtensionInterfaceVariantNewNil>("variant_new_nil")(result);
        error->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
        return;
    }
    auto call=get_api<GDExtensionInterfaceVariantCall>("variant_call");
    auto array_length=[&](GDExtensionConstVariantPtr array) {
        VariantBuffer size;
        call(const_cast<void *>(array),&keys[5],nullptr,0,&size,error);
        const auto count=*static_cast<int64_t *>(internal_value(&size,GDEXTENSION_VARIANT_TYPE_INT));
        destroy_variant(size);
        return count;
    };
    auto length=array_length(args[0]);
    if (length==0 || array_length(args[1])!=length) {
        get_api<GDExtensionInterfaceVariantNewCopy>("variant_new_copy")(result,args[0]);
        return;
    }
    TypeBuffer empty;
    get_api<GDExtensionInterfaceVariantGetPtrConstructor>("variant_get_ptr_constructor")(positions_type,0)(&empty,nullptr);
    from_type(positions_type)(result,&empty);
    get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(positions_type)(&empty);
    VariantBuffer resize_to,resize_result;
    from_type(GDEXTENSION_VARIANT_TYPE_INT)(&resize_to,&length);
    const GDExtensionConstVariantPtr resize_args[]={&resize_to};
    call(result,&keys[6],resize_args,1,&resize_result,error);
    const bool resized=error->error==GDEXTENSION_CALL_OK &&
        *static_cast<int64_t *>(internal_value(&resize_result,GDEXTENSION_VARIANT_TYPE_INT))==0;
    destroy_variant(resize_result);
    destroy_variant(resize_to);
    if (!resized) return;

    auto input_index=get_api<GDExtensionInterfacePackedVector3ArrayOperatorIndexConst>(
        "packed_vector3_array_operator_index_const");
    auto time_index=get_api<GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst>(
        "packed_float32_array_operator_index_const");
    auto output_index=get_api<GDExtensionInterfacePackedVector3ArrayOperatorIndex>(
        "packed_vector3_array_operator_index");
    const auto positions=internal_value(args[0],positions_type);
    const auto times=internal_value(args[1],times_type);
    const auto output=internal_value(result,positions_type);
    const UObject context{args[2]};

    FTransformTrajectory input,adjusted;
    constexpr int batch_size=sizeof(input.Samples.data)/sizeof(input.Samples.data[0]);
    for (int64_t start=0;start<length;start+=batch_size) {
        const auto remaining=length-start;
        input.Samples.count=remaining<batch_size ? static_cast<int>(remaining) : batch_size;
        for (int i=0;i<input.Samples.count;++i) {
            auto &sample=input.Samples[i];
            sample.Position=to_ue(*static_cast<const GodotVector *>(input_index(positions,start+i)));
            sample.TimeInSeconds=*time_index(times,start+i);
        }
        FPoseSearchTrajectory_WorldCollisionResults collision;
        UPoseSearchTrajectoryLibrary::HandleTransformTrajectoryWorldCollisionsWithGravity(&context,input,
            {},false,{},.01f,adjusted,collision,0,false,{},0,true,150.f,{},{},0.f);
        for (int i=0;i<input.Samples.count;++i) {
            auto *position=static_cast<GodotVector *>(output_index(output,start+i));
            *position=*static_cast<const GodotVector *>(input_index(positions,start+i));
            if (adjusted.Samples[i].Position.Z!=input.Samples[i].Position.Z)
                position->y=float(adjusted.Samples[i].Position.Z*.01);
        }
    }
}

void register_trajectory_cmc(GDExtensionInterfaceGetProcAddress api,GDExtensionClassLibraryPtr library,void *klass) {
    godot=api;
    auto make=get_api<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars");
    const char *names[]={"cmc_prediction","state","floor_query","","call","size","resize",
        "project_trajectory_to_floor","positions","times"};
    for (int i=0;i<10;++i) make(&keys[i],names[i],0);
    void *empty=nullptr;
    auto packed=GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT64_ARRAY;
    GDExtensionPropertyInfo arguments[]={{packed,&keys[1],&keys[3],0,&empty,6},
        {GDEXTENSION_VARIANT_TYPE_CALLABLE,&keys[2],&keys[3],0,&empty,6}};
    GDExtensionPropertyInfo output{packed,&keys[3],&keys[3],0,&empty,6};
    GDExtensionClassMethodArgumentMetadata metadata[2]{};
    GDExtensionClassMethodInfo method{};
    method.name=&keys[0];
    method.call_func=predict;
    method.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value=1;
    method.return_value_info=&output;
    method.argument_count=2;
    method.arguments_info=arguments;
    method.arguments_metadata=metadata;
    get_api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method")(library,klass,&method);
    constexpr auto positions=GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
    GDExtensionPropertyInfo projection_arguments[]={{positions,&keys[8],&keys[3],0,&empty,6},
        {GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,&keys[9],&keys[3],0,&empty,6},
        {GDEXTENSION_VARIANT_TYPE_CALLABLE,&keys[2],&keys[3],0,&empty,6}};
    GDExtensionPropertyInfo projection_output{positions,&keys[3],&keys[3],0,&empty,6};
    GDExtensionClassMethodArgumentMetadata projection_metadata[3]{};
    method.name=&keys[7];
    method.call_func=project_to_floor;
    method.return_value_info=&projection_output;
    method.argument_count=3;
    method.arguments_info=projection_arguments;
    method.arguments_metadata=projection_metadata;
    get_api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method")(library,klass,&method);
}

void unregister_trajectory_cmc() {
    auto release=get_api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &key : keys) release(&key);
}
}
