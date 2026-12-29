#pragma once

// Godot adapter for the debug draw overload compiled from the local UE installation.
#include <vector>

namespace trajectory_debug_draw {
using int32 = int32_t;
struct GodotVector { float x, y, z; };
struct FVector {
    double x, y, z;
    static const FVector UpVector;
    FVector operator+(FVector b) const { return {x + b.x, y + b.y, z + b.z}; }
    FVector operator*(double scale) const { return {x * scale, y * scale, z * scale}; }
    GodotVector godot_position() const {
        return {float(y * .01), float(z * .01), float(-x * .01)};
    }
};
inline const FVector FVector::UpVector{0, 0, 1};

struct FColor {
    uint8_t r, g, b, a;
    constexpr FColor(uint8_t red, uint8_t green, uint8_t blue, uint8_t alpha = 255)
        : r(red), g(green), b(blue), a(alpha) {}
    static const FColor Red, Orange, Blue, Turquoise, Black;
};
enum class EAxis { X, Y };
struct FRotator {
    // The Godot motion query supplies world yaw as a unit forward vector.
    FVector forward;
    explicit FRotator(FVector direction) : forward(direction) {}
};
struct FRotationMatrix {
    FRotator rotation;
    explicit FRotationMatrix(FRotator value) : rotation(value) {}
    FVector GetScaledAxis(EAxis axis) const {
        auto forward = rotation.forward;
        if (axis == EAxis::X) return forward;
        const double horizontal = hypot(forward.x, forward.y);
        if (horizontal == 0) return {0, 1, 0};
        return {-forward.y / horizontal, forward.x / horizontal, 0};
    }
};
struct Sample {
    FVector Position;
    FVector Facing;
    float TimeInSeconds;
};
struct SampleArray : std::vector<Sample> {
    int32 Num() const { return int32(size()); }
};
struct FTransformTrajectory { SampleArray Samples; };
struct FMath {
    static int Max(int a, int b) { return a > b ? a : b; }
    static int Min(int a, int b) { return a < b ? a : b; }
};
constexpr int SDPG_Foreground = 1;

struct FAnimInstanceProxy {
    // Three vectors per command. A negative red channel encodes a sphere;
    // the second vector then holds radius in metres and the segment count.
    std::vector<GodotVector> commands;
    void AnimDrawDebugSphere(FVector center, float radius, int segments, FColor color,
                             bool, float, float, int) {
        commands.push_back(center.godot_position());
        commands.push_back({radius * .01f, float(segments), 0});
        commands.push_back({float(int(color.r) - 256), float(color.g), float(color.b)});
    }
    void AnimDrawDebugLine(FVector from, FVector to, FColor color, bool, float, float, int) {
        commands.push_back(from.godot_position());
        commands.push_back(to.godot_position());
        commands.push_back({float(color.r), float(color.g), float(color.b)});
    }
};
struct UTransformTrajectoryBlueprintLibrary {
    static void DebugDrawTrajectory(const FTransformTrajectory&, FAnimInstanceProxy&,
                                    float, float, int, int);
};

#include "trajectory_debug_draw_source.h"

constexpr auto vector_array = GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
constexpr auto float_array = GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY;
constexpr auto int_type = GDEXTENSION_VARIANT_TYPE_INT;
constexpr GDExtensionVariantType types[]{vector_array, vector_array, float_array};
enum Label { BUILD, SIZE, RESIZE, POINTS, FACINGS, TIMES, EMPTY, LABEL_COUNT };
void *labels[LABEL_COUNT]{};
GDExtensionInterfaceVariantCall call;
GDExtensionInterfaceVariantGetType variant_type;
GDExtensionInterfaceVariantDestroy destroy_variant;
GDExtensionVariantGetInternalPtrFunc vector_data, time_data, integer;
GDExtensionInterfacePackedVector3ArrayOperatorIndexConst read_vector;
GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst read_time;
GDExtensionInterfacePackedVector3ArrayOperatorIndex write_vector;
GDExtensionVariantFromTypeConstructorFunc store_vector_array, store_integer;
GDExtensionPtrConstructor create_vector_array;
GDExtensionPtrDestructor destroy_vector_array;

int64_t array_size(GDExtensionConstVariantPtr value, GDExtensionCallError *error) {
    alignas(16) unsigned char length[64];
    call(const_cast<void *>(value), &labels[SIZE], nullptr, 0, length, error);
    const auto size = error->error == GDEXTENSION_CALL_OK
        ? *static_cast<int64_t *>(integer(length)) : 0;
    destroy_variant(length);
    return size;
}

void build_commands(void *, void *, const GDExtensionConstVariantPtr *args, GDExtensionInt argc,
                    GDExtensionVariantPtr result, GDExtensionCallError *error) {
    alignas(16) unsigned char empty_array[64];
    create_vector_array(empty_array, nullptr);
    store_vector_array(result, empty_array);
    destroy_vector_array(empty_array);
    error->error = GDEXTENSION_CALL_OK;
    if (argc != 3) {
        error->error = argc < 3 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected = 3;
        return;
    }
    for (int index = 0; index < 3; ++index) {
        if (variant_type(args[index]) != types[index]) {
            error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
            error->argument = index;
            error->expected = types[index];
            return;
        }
    }
    const auto count = array_size(args[0], error);
    if (count < 1 || count > 10000 || count != array_size(args[1], error) ||
        count != array_size(args[2], error)) return;

    FTransformTrajectory trajectory;
    trajectory.Samples.reserve(count);
    auto points = vector_data(const_cast<void *>(args[0]));
    auto facings = vector_data(const_cast<void *>(args[1]));
    auto times = time_data(const_cast<void *>(args[2]));
    for (int64_t index = 0; index < count; ++index) {
        const auto position = *static_cast<const GodotVector *>(read_vector(points, index));
        const auto facing = *static_cast<const GodotVector *>(read_vector(facings, index));
        trajectory.Samples.push_back({
            {-double(position.z) * 100, double(position.x) * 100, double(position.y) * 100},
            {-double(facing.z), double(facing.x), double(facing.y)},
            *read_time(times, index),
        });
    }

    FAnimInstanceProxy proxy;
    proxy.commands.reserve(size_t(count) * 12);
    UTransformTrajectoryBlueprintLibrary::DebugDrawTrajectory(trajectory, proxy, 0, 0, -1, -1);

    alignas(16) unsigned char length[64], resized[64];
    int64_t command_size = int64_t(proxy.commands.size());
    const GDExtensionConstVariantPtr resize_args[]{length};
    store_integer(length, &command_size);
    call(result, &labels[RESIZE], resize_args, 1, resized, error);
    destroy_variant(resized);
    destroy_variant(length);
    if (error->error != GDEXTENSION_CALL_OK) return;
    auto output = vector_data(result);
    for (int64_t index = 0; index < command_size; ++index)
        *static_cast<GodotVector *>(write_vector(output, index)) = proxy.commands[index];
}

} // namespace trajectory_debug_draw

inline void register_trajectory_debug_draw(GDExtensionInterfaceGetProcAddress proc,
                                           GDExtensionClassLibraryPtr library,
                                           GDExtensionConstStringNamePtr owner) {
    using namespace trajectory_debug_draw;
#define DEBUG_BIND(type, name) reinterpret_cast<GDExtensionInterface##type>(proc(name))
    auto new_name = DEBUG_BIND(StringNameNewWithLatin1Chars, "string_name_new_with_latin1_chars");
    auto internal = DEBUG_BIND(GetVariantGetInternalPtrFunc, "variant_get_ptr_internal_getter");
    auto store = DEBUG_BIND(GetVariantFromTypeConstructor, "get_variant_from_type_constructor");
    call = DEBUG_BIND(VariantCall, "variant_call");
    variant_type = DEBUG_BIND(VariantGetType, "variant_get_type");
    destroy_variant = DEBUG_BIND(VariantDestroy, "variant_destroy");
    vector_data = internal(vector_array);
    time_data = internal(float_array);
    integer = internal(int_type);
    read_vector = DEBUG_BIND(PackedVector3ArrayOperatorIndexConst, "packed_vector3_array_operator_index_const");
    read_time = DEBUG_BIND(PackedFloat32ArrayOperatorIndexConst, "packed_float32_array_operator_index_const");
    write_vector = DEBUG_BIND(PackedVector3ArrayOperatorIndex, "packed_vector3_array_operator_index");
    store_vector_array = store(vector_array);
    store_integer = store(int_type);
    create_vector_array = DEBUG_BIND(VariantGetPtrConstructor, "variant_get_ptr_constructor")(vector_array, 0);
    destroy_vector_array = DEBUG_BIND(VariantGetPtrDestructor, "variant_get_ptr_destructor")(vector_array);

    const char *names[]{"trajectory_debug_draw", "size", "resize", "points", "facings", "times", ""};
    for (int index = 0; index < LABEL_COUNT; ++index)
        new_name(&labels[index], names[index], 0);
    void *empty_string = nullptr;
    GDExtensionPropertyInfo arguments[3]{};
    GDExtensionClassMethodArgumentMetadata metadata[3]{};
    for (int index = 0; index < 3; ++index)
        arguments[index] = {types[index], &labels[POINTS + index], &labels[EMPTY], 0, &empty_string, 6};
    GDExtensionPropertyInfo output{vector_array, &labels[EMPTY], &labels[EMPTY], 0, &empty_string, 6};
    GDExtensionClassMethodInfo method{};
    method.name = &labels[BUILD];
    method.call_func = build_commands;
    method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value = 1;
    method.return_value_info = &output;
    method.argument_count = 3;
    method.arguments_info = arguments;
    method.arguments_metadata = metadata;
    DEBUG_BIND(ClassdbRegisterExtensionClassMethod, "classdb_register_extension_class_method")(
        library, owner, &method);
#undef DEBUG_BIND
}

inline void unregister_trajectory_debug_draw(GDExtensionInterfaceGetProcAddress proc) {
    auto destructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(
        proc("variant_get_ptr_destructor"));
    auto release = destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &label : trajectory_debug_draw::labels) release(&label);
}
