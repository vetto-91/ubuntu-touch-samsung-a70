/*
 * Minimal static DRM/KMS CRTC primer for Samsung Galaxy A70 (sm6150 / sde_drm).
 *
 * On Qualcomm sm6150 (Linux 4.14), the AMOLED DSI connector (card0-DSI-1) starts
 * with no CRTC attached until a DRM client calls SETCRTC. LVGL/unl0kr expects an
 * active CRTC on the connector, so this helper binds the first available CRTC to
 * card0-DSI-1 with a 1-frame dumb buffer, drops DRM master so unl0kr can take
 * over, and stays alive until SIGTERM so the dumb framebuffer remains valid.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <drm/drm.h>
#include <drm/drm_mode.h>

static volatile sig_atomic_t running = 1;
static void on_sig(int s) { (void)s; running = 0; }

int main(void) {
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);

    int fd = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
    if (fd < 0) { perror("drm-prime: open /dev/dri/card0"); return 1; }

    struct drm_mode_card_res res = {0};
    if (ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) < 0) {
        perror("drm-prime: GETRESOURCES(1)"); return 1;
    }
    uint32_t *crtcs = calloc(res.count_crtcs + 1, sizeof(uint32_t));
    uint32_t *conns = calloc(res.count_connectors + 1, sizeof(uint32_t));
    uint32_t *encs  = calloc(res.count_encoders + 1, sizeof(uint32_t));
    uint32_t *fbs   = calloc(res.count_fbs + 1, sizeof(uint32_t));
    res.crtc_id_ptr = (uintptr_t)crtcs;
    res.connector_id_ptr = (uintptr_t)conns;
    res.encoder_id_ptr = (uintptr_t)encs;
    res.fb_id_ptr = (uintptr_t)fbs;
    if (ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) < 0) {
        perror("drm-prime: GETRESOURCES(2)"); return 1;
    }

    uint32_t chosen_conn = 0, chosen_crtc = 0;
    struct drm_mode_modeinfo chosen_mode = {0};

    for (uint32_t i = 0; i < res.count_connectors && !chosen_conn; i++) {
        struct drm_mode_get_connector c = {0};
        c.connector_id = conns[i];
        if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c) < 0) continue;
        if (c.connection != 1 || c.count_modes == 0 || c.connector_type != DRM_MODE_CONNECTOR_DSI)
            continue;
        struct drm_mode_modeinfo *modes = calloc(c.count_modes, sizeof(*modes));
        uint32_t *c_encs = calloc(c.count_encoders + 1, sizeof(uint32_t));
        uint32_t *props = calloc(c.count_props + 1, sizeof(uint32_t));
        uint64_t *pvals = calloc(c.count_props + 1, sizeof(uint64_t));
        c.modes_ptr = (uintptr_t)modes;
        c.encoders_ptr = (uintptr_t)c_encs;
        c.props_ptr = (uintptr_t)props;
        c.prop_values_ptr = (uintptr_t)pvals;
        if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c) == 0 && c.count_modes > 0) {
            for (uint32_t e = 0; e < c.count_encoders && !chosen_crtc; e++) {
                struct drm_mode_get_encoder enc = {0};
                enc.encoder_id = c_encs[e];
                if (ioctl(fd, DRM_IOCTL_MODE_GETENCODER, &enc) < 0) continue;
                for (uint32_t k = 0; k < res.count_crtcs; k++) {
                    if (enc.possible_crtcs & (1u << k)) {
                        chosen_crtc = crtcs[k];
                        chosen_conn = c.connector_id;
                        chosen_mode = modes[0];
                        break;
                    }
                }
            }
        }
        free(modes); free(c_encs); free(props); free(pvals);
    }

    if (!chosen_conn || !chosen_crtc) {
        fprintf(stderr, "drm-prime: no DSI connector/CRTC found\n");
        return 1;
    }

    struct drm_mode_create_dumb creq = {0};
    creq.width = chosen_mode.hdisplay;
    creq.height = chosen_mode.vdisplay;
    creq.bpp = 32;
    if (ioctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &creq) < 0) {
        perror("drm-prime: CREATE_DUMB"); return 1;
    }

    struct drm_mode_fb_cmd fb = {0};
    fb.width = creq.width;
    fb.height = creq.height;
    fb.pitch = creq.pitch;
    fb.bpp = 32;
    fb.depth = 24;
    fb.handle = creq.handle;
    if (ioctl(fd, DRM_IOCTL_MODE_ADDFB, &fb) < 0) {
        perror("drm-prime: ADDFB"); return 1;
    }

    struct drm_mode_crtc crtc = {0};
    crtc.crtc_id = chosen_crtc;
    crtc.fb_id = fb.fb_id;
    crtc.set_connectors_ptr = (uintptr_t)&chosen_conn;
    crtc.count_connectors = 1;
    crtc.mode = chosen_mode;
    crtc.mode_valid = 1;
    if (ioctl(fd, DRM_IOCTL_MODE_SETCRTC, &crtc) < 0) {
        perror("drm-prime: SETCRTC"); return 1;
    }

    if (ioctl(fd, DRM_IOCTL_DROP_MASTER, 0) < 0) {
        perror("drm-prime: DROP_MASTER");
    }

    while (running) pause();

    ioctl(fd, DRM_IOCTL_MODE_RMFB, &fb.fb_id);
    close(fd);
    return 0;
}
