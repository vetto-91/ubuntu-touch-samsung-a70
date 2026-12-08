/*
 * Minimal Android Bionic audio HAL wrapper for Samsung Galaxy A70 (a70q) on Halium 11.
 *
 * Halium 11 GSI's /system/lib64/hw/audio.hidl_compat.default.so exposes
 * AUDIO_DEVICE_API_VERSION_2_0 (0x0200) and leaves create_audio_patch /
 * release_audio_patch as NULL. On Samsung Android 11 (android.hardware.audio@6.0),
 * Stream::setParameters("routing=...") is ignored, leaving all playback stuck on
 * the speaker (no 3.5 mm headphones and no earpiece).
 *
 * This wrapper proxies HMI->methods->open() to the real audio.hidl_compat.default.so,
 * upgrades common.version to AUDIO_DEVICE_API_VERSION_3_0 (0x0300), and wires
 * create_audio_patch / release_audio_patch directly to DeviceHalInterface's
 * vtable slots (verified against Halium 11 libaudiohal@6.0.so).
 */

typedef unsigned short uint16_t;
typedef unsigned int uint32_t;
typedef unsigned long uint64_t;
#define NULL ((void *)0)

#define RTLD_NOW 2

extern void *dlopen(const char *filename, int flag);
extern void *dlsym(void *handle, const char *symbol);
extern int __android_log_print(int prio, const char *tag, const char *fmt, ...);

#define LOGI(...) __android_log_print(4, "audio_compat_v3", __VA_ARGS__)
#define LOGE(...) __android_log_print(6, "audio_compat_v3", __VA_ARGS__)

struct hw_module_t;
struct hw_device_t;

struct hw_module_methods_t {
    int (*open)(const struct hw_module_t *module, const char *id,
                struct hw_device_t **device);
};

struct hw_module_t {
    uint32_t tag;
    uint16_t module_api_version;
    uint16_t hal_api_version;
    const char *id;
    const char *name;
    const char *author;
    struct hw_module_methods_t *methods;
    void *dso;
    uint64_t reserved[32 - 7];
};

typedef int (*create_audio_patch_vfn)(void *iface,
                                      unsigned int num_sources,
                                      const void *sources,
                                      unsigned int num_sinks,
                                      const void *sinks,
                                      int *patch);

typedef int (*release_audio_patch_vfn)(void *iface, int patch);

/* Verified offsets in Halium 11 audio.hidl_compat.default.so (aarch64):
 *   wrapper_audio_device.hw_device.common.version       = offset 4   (uint32_t)
 *   wrapper_audio_device.hw_device.create_audio_patch   = offset 272 (void*)
 *   wrapper_audio_device.hw_device.release_audio_patch  = offset 280 (void*)
 *   wrapper_audio_device.deviceIface (DeviceHalInterface*) = offset 320 (void*)
 *   DeviceHalInterface::createAudioPatch  = vtable slot 22 (offset 176)
 *   DeviceHalInterface::releaseAudioPatch = vtable slot 23 (offset 184)
 */
#define OFF_COMMON_VERSION       4
#define OFF_CREATE_AUDIO_PATCH   272
#define OFF_RELEASE_AUDIO_PATCH  280
#define OFF_DEVICE_IFACE         320
#define VT_CREATE_AUDIO_PATCH    22
#define VT_RELEASE_AUDIO_PATCH   23
#define AUDIO_DEVICE_API_V3_0    0x0300U

static int proxy_create_audio_patch(void *dev,
                                    unsigned int num_sources,
                                    const void *sources,
                                    unsigned int num_sinks,
                                    const void *sinks,
                                    int *handle)
{
    void *iface = *(void **)((char *)dev + OFF_DEVICE_IFACE);
    if (!iface)
        return -19; /* -ENODEV */
    void **vtable = *(void ***)iface;
    create_audio_patch_vfn fn = (create_audio_patch_vfn)vtable[VT_CREATE_AUDIO_PATCH];
    int rc = fn(iface, num_sources, sources, num_sinks, sinks, handle);
    LOGI("create_audio_patch(src=%u, sink=%u) -> rc=%d handle=%d", num_sources, num_sinks, rc, handle ? *handle : -1);
    return rc;
}

static int proxy_release_audio_patch(void *dev, int handle)
{
    void *iface = *(void **)((char *)dev + OFF_DEVICE_IFACE);
    if (!iface)
        return -19; /* -ENODEV */
    void **vtable = *(void ***)iface;
    release_audio_patch_vfn fn = (release_audio_patch_vfn)vtable[VT_RELEASE_AUDIO_PATCH];
    int rc = fn(iface, handle);
    LOGI("release_audio_patch(handle=%d) -> rc=%d", handle, rc);
    return rc;
}

static int proxy_open(const struct hw_module_t *module, const char *id,
                      struct hw_device_t **device)
{
    (void)module;
    static void *real_dso = NULL;
    static const struct hw_module_t *real_hmi = NULL;

    LOGI("proxy_open(id=%s)", id ? id : "(null)");
    if (!real_hmi) {
        real_dso = dlopen("/system/lib64/hw/audio.hidl_compat.default.so", RTLD_NOW);
        if (!real_dso)
            real_dso = dlopen("/android/system/lib64/hw/audio.hidl_compat.default.so", RTLD_NOW);
        if (!real_dso) {
            LOGE("dlopen(audio.hidl_compat.default.so) failed");
            return -2; /* -ENOENT */
        }
        real_hmi = (const struct hw_module_t *)dlsym(real_dso, "HMI");
        if (!real_hmi || real_hmi == module || !real_hmi->methods || !real_hmi->methods->open) {
            LOGE("dlsym(HMI) failed or recursive");
            real_hmi = NULL;
            return -22; /* -EINVAL */
        }
    }

    int rc = real_hmi->methods->open(real_hmi, id, device);
    LOGI("real open() -> rc=%d dev=%p", rc, device ? (void *)*device : NULL);
    if (rc == 0 && device && *device) {
        char *d = (char *)(*device);
        *(uint32_t *)(d + OFF_COMMON_VERSION) = AUDIO_DEVICE_API_V3_0;
        *(void **)(d + OFF_CREATE_AUDIO_PATCH) = (void *)proxy_create_audio_patch;
        *(void **)(d + OFF_RELEASE_AUDIO_PATCH) = (void *)proxy_release_audio_patch;
        LOGI("upgraded to v3.0 with create/release_audio_patch (iface=%p)", *(void **)(d + OFF_DEVICE_IFACE));
    }
    return rc;
}

static struct hw_module_methods_t proxy_methods = {
    .open = proxy_open,
};

__attribute__((visibility("default")))
struct hw_module_t HMI = {
    .tag = 0x48574d54U, /* HARDWARE_MODULE_TAG ('HWMT') */
    .module_api_version = 0x0100, /* AUDIO_MODULE_API_VERSION_0_1 */
    .hal_api_version = 0x0000,
    .id = "audio",
    .name = "Audio HIDL Compat v3 Wrapper (a70q)",
    .author = "ubuntu-touch-samsung-a70",
    .methods = &proxy_methods,
};
