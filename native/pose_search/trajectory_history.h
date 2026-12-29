#pragma once

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <vector>

namespace trajectory_history {
using int32 = int32_t;

struct FVector {
    double x = 0, y = 0, z = 0;
    FVector operator+(FVector b) const { return {x + b.x, y + b.y, z + b.z}; }
    FVector operator-(FVector b) const { return {x - b.x, y - b.y, z - b.z}; }
    FVector operator*(double k) const { return {x * k, y * k, z * k}; }
    double dot(FVector b) const { return x * b.x + y * b.y + z * b.z; }
    FVector cross(FVector b) const {
        return {y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x};
    }
};

struct FQuat {
    FVector v;
    double w = 1;
    static const FQuat Identity;
    FQuat Inverse() const { return {v * -1., w}; }
    FQuat operator*(FQuat b) const {
        return {b.v * w + v * b.w + v.cross(b.v), w * b.w - v.dot(b.v)};
    }
    FQuat GetNormalized() const {
        const double inv = 1. / std::sqrt(w * w + v.dot(v));
        return {v * inv, w * inv};
    }
    FVector RotateVector(FVector p) const {
        const auto twice = v.cross(p) * 2.;
        return p + twice * w + v.cross(twice);
    }
    static FQuat MakeFromRotationVector(FVector v) {
        const auto angle = std::sqrt(v.dot(v));
        return {v * (angle > 1e-8 ? std::sin(angle * .5) / angle : .5), std::cos(angle * .5)};
    }
    static FQuat Slerp(FQuat a, FQuat b, float t) {
        const auto cosine = a.v.dot(b.v) + a.w * b.w;
        const auto absolute = std::abs(cosine);
        double wa = 1. - t, wb = t;
        if (absolute < .9999) {
            const auto theta = std::acos(absolute);
            wa = std::sin((1. - t) * theta) / std::sin(theta);
            wb = std::sin(t * theta) / std::sin(theta);
        }
        if (cosine < 0.) wb = -wb;
        return FQuat{a.v * wa + b.v * wb, a.w * wa + b.w * wb}.GetNormalized();
    }
};
inline const FQuat FQuat::Identity{};

struct FMath {
    static float Max(float a, float b) { return std::max(a, b); }
    static float Abs(float x) { return std::abs(x); }
    static float Clamp(float x, float a, float b) { return std::clamp(x, a, b); }
    static int32 FloorToInt32(float x) { return int32(std::floor(x)); }
    static FVector DegreesToRadians(FVector v) { return v * .01745329251994329577; }
    static FVector Lerp(FVector a, FVector b, float t) { return a + (b - a) * t; }
};

template <typename T> struct TArray : std::vector<T> {
    int32 Num() const { return int32(this->size()); }
    void SetNumUninitialized(int32 n) { this->resize(n); }
};

struct FTransform {
    FVector position;
    FQuat facing;
    FVector GetLocation() const { return position; }
    FQuat GetRotation() const { return facing; }
};

struct FTrajectorySampleInfo {
    double SimTimeMs;
    FTransform Transform;
};
struct Sample {
    float TimeInSeconds;
    FVector Position;
    FQuat Facing;
};
struct FTransformTrajectory { TArray<Sample> Samples; };
struct FPoseSearchTrajectoryData {
    struct FSampling {
        int32 NumHistorySamples;
        int32 NumPredictionSamples;
        float SecondsPerHistorySample;
        float SecondsPerPredictionSample;
    };
};

struct UPoseSearchTrajectoryLibrary {
    static void InitTrajectorySamples(FTransformTrajectory &, FVector, FQuat,
        const FPoseSearchTrajectoryData::FSampling &, float);
    static void UpdateHistory_TransformHistoryInternal(FTransformTrajectory &, FVector, FVector,
        FQuat, FVector, bool, const FPoseSearchTrajectoryData::FSampling &, float);
};
struct FMoverPredictTrajectoryParams {
    int32 NumPredictionSamples;
    float SecondsPerSample;
    bool bUseVisualComponentRoot, bDisableGravity;
};
// Godot supplies the visual-root samples from its Mover mode simulation.
struct UMoverComponent {
    TArray<FTrajectorySampleInfo> samples;
    TArray<FTrajectorySampleInfo> GetPredictedTrajectory(FMoverPredictTrajectoryParams) {
        return std::move(samples);
    }
};
struct UMoverTrajectoryPredictor {
    static void Predict(UMoverComponent &, FTransformTrajectory &, int32, float, int32, float, bool);
};

#define check(condition) assert(condition)
#define UE_LOGF(...) ((void)0)
static constexpr float UE_SMALL_NUMBER = 1e-8f;
#include "trajectory_history_source.h"
#undef UE_LOGF
#undef check

static constexpr auto array_type = GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT64_ARRAY;
static GDExtensionInterfaceGetProcAddress proc;
static void *labels[6];
#define HISTORY_BIND(type, name) auto name = reinterpret_cast<GDExtensionInterface##type>(proc(#name))

struct Buffer {
    const double *data = nullptr;
    int64_t size = 0;
    double operator[](int i) const { return data[i]; }
};

static Buffer read(GDExtensionConstVariantPtr arg) {
    HISTORY_BIND(VariantCall, variant_call);
    HISTORY_BIND(VariantDestroy, variant_destroy);
    HISTORY_BIND(GetVariantGetInternalPtrFunc, variant_get_ptr_internal_getter);
    HISTORY_BIND(PackedFloat64ArrayOperatorIndexConst, packed_float64_array_operator_index_const);
    auto value = const_cast<void *>(arg);
    alignas(16) unsigned char length[64];
    GDExtensionCallError error{};
    variant_call(value, &labels[2], nullptr, 0, length, &error);
    const auto size = *static_cast<const int64_t *>(
        variant_get_ptr_internal_getter(GDEXTENSION_VARIANT_TYPE_INT)(length));
    variant_destroy(length);
    const auto array = variant_get_ptr_internal_getter(array_type)(value);
    return {size > 0 ? packed_float64_array_operator_index_const(array, 0) : nullptr, size};
}

static FVector read_vector(const double *data) { return {data[0], data[1], data[2]}; }
static FQuat read_quat(const double *data) { return {read_vector(data), data[3]}; }

static FTransformTrajectory read_trajectory(Buffer data) {
    FTransformTrajectory result;
    result.Samples.reserve(data.size / 8);
    for (int64_t i = 0; i + 7 < data.size; i += 8) {
        result.Samples.push_back({float(data.data[i]), read_vector(data.data + i + 1),
                                  read_quat(data.data + i + 4)});
    }
    return result;
}

static void write(GDExtensionVariantPtr result, const FTransformTrajectory &trajectory) {
    HISTORY_BIND(VariantCall, variant_call);
    HISTORY_BIND(VariantDestroy, variant_destroy);
    HISTORY_BIND(VariantConstruct, variant_construct);
    HISTORY_BIND(GetVariantFromTypeConstructor, get_variant_from_type_constructor);
    HISTORY_BIND(GetVariantGetInternalPtrFunc, variant_get_ptr_internal_getter);
    HISTORY_BIND(PackedFloat64ArrayOperatorIndex, packed_float64_array_operator_index);
    GDExtensionCallError error{};
    variant_construct(array_type, result, nullptr, 0, &error);
    int64_t count = trajectory.Samples.Num() * 8;
    if (!count) return;
    alignas(16) unsigned char length[64], resize_result[64];
    get_variant_from_type_constructor(GDEXTENSION_VARIANT_TYPE_INT)(length, &count);
    const GDExtensionConstVariantPtr args[] = {length};
    variant_call(result, &labels[3], args, 1, resize_result, &error);
    variant_destroy(length);
    variant_destroy(resize_result);
    if (error.error != GDEXTENSION_CALL_OK) return;
    auto array = variant_get_ptr_internal_getter(array_type)(result);
    for (int32 i = 0; i < trajectory.Samples.Num(); ++i) {
        const auto &s = trajectory.Samples[i];
        const double values[] = {s.TimeInSeconds, s.Position.x, s.Position.y, s.Position.z,
                                 s.Facing.v.x, s.Facing.v.y, s.Facing.v.z, s.Facing.w};
        for (int j = 0; j < 8; ++j) *packed_float64_array_operator_index(array, i * 8 + j) = values[j];
    }
}

static FTransformTrajectory step(Buffer frame, Buffer state, Buffer settings) {
    if (settings.size != 5 || state.size != 14 ||
        !(settings[0] >= 0 && settings[0] <= 1024 && settings[1] >= 0 && settings[1] <= 1024)) return {};
    const FPoseSearchTrajectoryData::FSampling sampling{
        int32(settings[0]), int32(settings[1]), float(settings[2]), float(settings[3])
    };
    auto trajectory = read_trajectory(frame);
    const float dt = float(state[0]);
    const auto position = read_vector(state.data + 1);
    const auto facing = read_quat(state.data + 4);
    UPoseSearchTrajectoryLibrary::InitTrajectorySamples(trajectory, position, facing, sampling, dt);
    UPoseSearchTrajectoryLibrary::UpdateHistory_TransformHistoryInternal(trajectory, position,
        read_vector(state.data + 8), facing, read_vector(state.data + 11), settings[4] != 0., sampling, dt);
    trajectory.Samples[sampling.NumHistorySamples] = {dt, position, facing};
    return trajectory;
}

static FTransformTrajectory resample(Buffer frame, Buffer raw, Buffer settings) {
    if (settings.size != 5 || raw.size < 16 || raw.size % 8 ||
        !(settings[0] >= 0 && settings[0] <= 1024 && settings[1] >= 0 && settings[1] <= 1024)) return {};
    auto trajectory = read_trajectory(frame);
    const int32 history = int32(settings[0]), future = int32(settings[1]);
    if (trajectory.Samples.Num() != history + 1 + future) return {};
    UMoverComponent mover;
    mover.samples.reserve(raw.size / 8);
    for (int64_t i = 0; i + 7 < raw.size; i += 8)
        mover.samples.push_back({raw.data[i], {read_vector(raw.data + i + 1), read_quat(raw.data + i + 4)}});
    UMoverTrajectoryPredictor::Predict(mover, trajectory, future, float(settings[3]), history, 1.f / 60.f, false);
    return trajectory;
}

template <FTransformTrajectory (*Run)(Buffer, Buffer, Buffer)>
static void invoke(void *, void *, const GDExtensionConstVariantPtr *args, GDExtensionInt argc,
                   GDExtensionVariantPtr result, GDExtensionCallError *error) {
    HISTORY_BIND(VariantGetType, variant_get_type);
    error->error = GDEXTENSION_CALL_OK;
    if (argc != 3 || variant_get_type(args[0]) != array_type ||
        variant_get_type(args[1]) != array_type || variant_get_type(args[2]) != array_type) {
        write(result, {});
        return;
    }
    write(result, Run(read(args[0]), read(args[1]), read(args[2])));
}
} // namespace trajectory_history

static void register_trajectory_history(GDExtensionInterfaceGetProcAddress interface,
                                         GDExtensionClassLibraryPtr library, void *owner) {
    using namespace trajectory_history;
    proc = interface;
    HISTORY_BIND(StringNameNewWithLatin1Chars, string_name_new_with_latin1_chars);
    HISTORY_BIND(ClassdbRegisterExtensionClassMethod, classdb_register_extension_class_method);
    const char *names[] = {"history_step", "mover_resample", "size", "resize", "data", ""};
    for (int i = 0; i < 6; ++i) string_name_new_with_latin1_chars(&labels[i], names[i], 0);
    void *empty_string = nullptr;
    GDExtensionPropertyInfo info{array_type, &labels[4], &labels[5], 0, &empty_string, 6};
    GDExtensionPropertyInfo arguments[] = {info, info, info};
    GDExtensionClassMethodArgumentMetadata metadata[3]{};
    GDExtensionClassMethodInfo method{};
    method.method_flags = GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value = true;
    method.return_value_info = &info;
    method.argument_count = 3;
    method.arguments_info = arguments;
    method.arguments_metadata = metadata;
    method.name = &labels[0];
    method.call_func = invoke<step>;
    classdb_register_extension_class_method(library, owner, &method);
    method.name = &labels[1];
    method.call_func = invoke<resample>;
    classdb_register_extension_class_method(library, owner, &method);
}

static void unregister_trajectory_history(GDExtensionInterfaceGetProcAddress interface) {
    using namespace trajectory_history;
    const auto get_destructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(
        interface("variant_get_ptr_destructor"));
    const auto destroy_name = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &label : labels) destroy_name(&label);
}
#undef HISTORY_BIND
