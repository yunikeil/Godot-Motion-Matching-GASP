// Exact branch-and-bound scan. All buffers are immutable, borrowed for this call.
// Uses Godot's C ABI so the only generated dependency is the engine's own header.
#include "gdextension_interface.h"
#include <math.h>
#ifdef GASP_UE_TRAJECTORY
#include "trajectory_cmc.h"
#include "trajectory_montage.h"
#include "trajectory_skew_warp.h"
#include "trajectory_history.h"
#include "trajectory_debug_draw.h"
#endif

namespace {
constexpr int width = 20;
constexpr int block = 12;
constexpr int contact = 13;
struct Vec { float x, y, z; };
struct Box { float x, z, max_x, max_z; };
struct Hit { int32_t frame = -1, tested = 0, skipped = 0, planted = 0; };

double lower_bound(const Box &b, Vec v) {
    double x = v.x < b.x ? double(b.x)-v.x : v.x > b.max_x ? double(v.x)-b.max_x : 0.;
    double z = v.z < b.z ? double(b.z)-v.z : v.z > b.max_z ? double(v.z)-b.max_z : 0.;
    return x*x + z*z;
}

// Parameters follow the channel weights: first, last, stride, support, plant
// threshold, best cost so far, support already found, optional per-frame costs.
Hit scan(const Vec *rows, const Vec *query, const double *weights, const Box *boxes,
         int frames, int parameters) {
    const double *p = weights + width;
    if (!(p[0] >= 0 && p[0] <= p[1] && p[1] < frames && p[2] >= 1 && p[2] <= 1024
          && p[3] >= -1 && p[3] <= 1)) return {-2};
    const int first = int(p[0]), last = int(p[1]), stride = int(p[2]), support = int(p[3]);
    const double *history = parameters >= width+7+frames ? p+7 : nullptr;
    double best = p[5];
    Hit hit;
    hit.planted = p[6] != 0;
    for (int i = first; i <= last; ) {
        int stop = last+1;
        if (boxes && stride == 1) {
            const int b = i / block;
            if ((b+1)*block < stop) stop = (b+1)*block;
            // A matching stance may supersede a cheaper non-matching result.
            if (support < 0 || hit.planted) {
                double bound = weights[0]*lower_bound(boxes[2*b],query[0])
                             + weights[1]*lower_bound(boxes[2*b+1],query[1]);
                if (bound > best + 1e-5*(1+fabs(best))) {
                    hit.skipped += stop-i;
                    i = stop;
                    continue;
                }
            }
        }
        for (; i < stop; i += stride) {
            const Vec *row = rows + i*width;
            double cost = history ? history[i] : 0.;
            if (isinf(cost)) continue;
            if (support >= 0) {
                bool match = (support ? row[contact].y : row[contact].x) > p[4];
                if (match && !hit.planted) {
                    hit.planted = 1;
                    best = INFINITY;
                } else if (hit.planted && !match) continue;
            }
            ++hit.tested;
            for (int j = 0; j < width && cost < best; ++j) {
                float x = row[j].x - query[j].x;
                float y = row[j].y - query[j].y;
                float z = row[j].z - query[j].z;
                cost += weights[j] * double(x*x + y*y + z*z);
            }
            if (cost < best) {
                best = cost;
                hit.frame = i;
            }
        }
    }
    return hit;
}

GDExtensionInterfaceGetProcAddress api;
GDExtensionClassLibraryPtr library;
#define BIND(type, name) auto name = reinterpret_cast<GDExtensionInterface##type>(api(#name))
GDExtensionInterfaceVariantGetType variant_type;
GDExtensionInterfaceVariantCall variant_call;
GDExtensionInterfaceVariantDestroy destroy;
GDExtensionInterfacePackedVector3ArrayOperatorIndexConst vectors;
GDExtensionInterfacePackedVector4ArrayOperatorIndexConst boxes;
GDExtensionInterfacePackedFloat64ArrayOperatorIndexConst numbers;
GDExtensionVariantGetInternalPtrFunc internal[4], integer;
GDExtensionVariantFromTypeConstructorFunc store_hit;
void *names[9];
constexpr GDExtensionVariantType types[] = {
    GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY,
    GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT64_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR4_ARRAY
};

void search(void *, void *, const GDExtensionConstVariantPtr *args, GDExtensionInt argc,
            GDExtensionVariantPtr result, GDExtensionCallError *error) {
    Hit hit{-2};
    error->error = GDEXTENSION_CALL_OK;
    int64_t lengths[4] = {};
    void *data[4];
    bool valid = argc == 4;
    for (int i = 0; i < 4 && valid; ++i) {
        if (variant_type(args[i]) != types[i]) { valid = false; break; }
        auto arg = const_cast<void *>(args[i]);
        alignas(16) unsigned char length[64];
        variant_call(arg, &names[3], nullptr, 0, length, error);
        valid = error->error == GDEXTENSION_CALL_OK;
        if (valid) lengths[i] = *static_cast<int64_t *>(integer(length));
        destroy(length);
        data[i] = internal[i](arg);
    }
    const auto frames = lengths[0]/width;
    if (valid && frames > 0 && frames <= 10000000 && lengths[0]%width == 0 &&
        lengths[1] == width && lengths[2] >= width+7 &&
        (!lengths[3] || lengths[3] >= 2*((frames+block-1)/block))) {
        hit = scan(static_cast<const Vec *>(vectors(data[0],0)),
                   static_cast<const Vec *>(vectors(data[1],0)), numbers(data[2],0),
                   lengths[3] ? static_cast<const Box *>(boxes(data[3],0)) : nullptr,
                   int(frames), int(lengths[2]));
    }
    store_hit(result, &hit);
}

void initialize(void *, GDExtensionInitializationLevel level) {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    BIND(ClassdbRegisterExtensionClass6, classdb_register_extension_class6);
    BIND(ClassdbRegisterExtensionClassMethod, classdb_register_extension_class_method);
    BIND(StringNameNewWithLatin1Chars, string_name_new_with_latin1_chars);
    BIND(GetVariantGetInternalPtrFunc, variant_get_ptr_internal_getter);
    BIND(GetVariantFromTypeConstructor, get_variant_from_type_constructor);
    variant_type = reinterpret_cast<decltype(variant_type)>(api("variant_get_type"));
    variant_call = reinterpret_cast<decltype(variant_call)>(api("variant_call"));
    destroy = reinterpret_cast<decltype(destroy)>(api("variant_destroy"));
    vectors = reinterpret_cast<decltype(vectors)>(api("packed_vector3_array_operator_index_const"));
    boxes = reinterpret_cast<decltype(boxes)>(api("packed_vector4_array_operator_index_const"));
    numbers = reinterpret_cast<decltype(numbers)>(api("packed_float64_array_operator_index_const"));
    integer = variant_get_ptr_internal_getter(GDEXTENSION_VARIANT_TYPE_INT);
    store_hit = get_variant_from_type_constructor(GDEXTENSION_VARIANT_TYPE_VECTOR4I);
    const char *labels[] = {"GaspPoseIndex", "RefCounted", "nearest", "size",
                            "rows", "query", "parameters", "bounds", ""};
    for (int i=0; i<9; ++i) string_name_new_with_latin1_chars(&names[i], labels[i], 0);
    GDExtensionClassCreationInfo6 info{};
    info.is_exposed = info.is_abstract = 1;
    info.free_instance_func = [](void *, void *) {};
    classdb_register_extension_class6(library, &names[0], &names[1], &info);
    void *empty_string = nullptr;
    GDExtensionPropertyInfo arguments[4]{};
    GDExtensionClassMethodArgumentMetadata metadata[4]{};
    for (int i=0; i<4; ++i) {
        internal[i] = variant_get_ptr_internal_getter(types[i]);
        arguments[i] = {types[i], &names[i+4], &names[8], 0, &empty_string, 6};
    }
    GDExtensionPropertyInfo output{GDEXTENSION_VARIANT_TYPE_VECTOR4I, &names[8], &names[8], 0, &empty_string, 6};
    GDExtensionClassMethodInfo method{};
    method.name = &names[2];
    method.call_func = search;
    method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method.has_return_value = 1;
    method.return_value_info = &output;
    method.argument_count = 4;
    method.arguments_info = arguments;
    method.arguments_metadata = metadata;
    classdb_register_extension_class_method(library, &names[0], &method);
#ifdef GASP_UE_TRAJECTORY
    gasp_cmc::register_trajectory_cmc(api, library, &names[0]);
    gasp_cmc::register_trajectory_montage(api, library, &names[0]);
    gasp_cmc::register_skew_warp(api, library, &names[0]);
    register_trajectory_history(api, library, &names[0]);
    register_trajectory_debug_draw(api, library, &names[0]);
#endif
}

void shutdown(void *, GDExtensionInitializationLevel level) {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    BIND(ClassdbUnregisterExtensionClass, classdb_unregister_extension_class);
    BIND(VariantGetPtrDestructor, variant_get_ptr_destructor);
    classdb_unregister_extension_class(library, &names[0]);
#ifdef GASP_UE_TRAJECTORY
    gasp_cmc::unregister_skew_warp();
    gasp_cmc::unregister_trajectory_montage();
    gasp_cmc::unregister_trajectory_cmc();
    unregister_trajectory_history(api);
    unregister_trajectory_debug_draw(api);
#endif
    auto release = variant_get_ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    for (auto &name : names) release(&name);
}
}

extern "C" __declspec(dllexport) GDExtensionBool gasp_pose_init(
        GDExtensionInterfaceGetProcAddress proc, GDExtensionClassLibraryPtr lib,
        GDExtensionInitialization *init) {
    api = proc;
    library = lib;
    *init = {GDEXTENSION_INITIALIZATION_SCENE, nullptr, initialize, shutdown};
    return 1;
}
