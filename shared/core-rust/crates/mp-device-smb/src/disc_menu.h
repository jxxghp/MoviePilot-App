/* 仅在已检查盘型的独立读盘实例上导航，正片读指针和字幕平面均不受影响。 */
#include <keys.h>
#include <overlay.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    BLURAY *disc;
    uint32_t *pixels;
    unsigned width, height;
    unsigned visible, flushed, invalid;
} MP_DISC_MENU;

/** 将有限范围的 BT.709 色度分量限制在 RGBA 通道范围内。 */
static unsigned menu_channel(int component) {
    return component < 0 ? 0 : component > 255 ? 255 : (unsigned)component;
}

/** 将原盘 IG 调色板转换为按字节排列的非预乘 RGBA。 */
static uint32_t menu_color(const BD_PG_PALETTE_ENTRY *entry) {
    int y = 298 * (entry->Y - 16) + 128;
    int cr = entry->Cr - 128, cb = entry->Cb - 128;
    unsigned r = menu_channel((y + 459 * cr) >> 8);
    unsigned g = menu_channel((y - 55 * cb - 136 * cr) >> 8);
    unsigned b = menu_channel((y + 541 * cb) >> 8);
    return r | (g << 8) | (b << 16) | ((uint32_t)entry->T << 24);
}

/** libbluray 在回调返回后回收图形，只在回调期间读取菜单的行程编码。 */
static void menu_overlay(void *context, const BD_OVERLAY *event) {
    MP_DISC_MENU *menu = context;
    if (!event || (event->plane == BD_OVERLAY_IG && event->cmd == BD_OVERLAY_CLOSE)) {
        free(menu->pixels);
        menu->pixels = NULL;
        menu->visible = 0;
        return;
    }
    if (event->plane != BD_OVERLAY_IG || menu->invalid) return;
    if (event->cmd == BD_OVERLAY_INIT) {
        free(menu->pixels);
        menu->pixels = NULL;
        menu->width = event->w;
        menu->height = event->h;
        menu->visible = menu->flushed = 0;
        if (!event->w || !event->h || event->w > 1920 || event->h > 1080 ||
            !(menu->pixels = calloc((size_t)event->w * event->h, sizeof(uint32_t)))) {
            menu->invalid = 1;
        }
        return;
    }
    if (!menu->pixels) return;
    if (event->cmd == BD_OVERLAY_FLUSH) {
        menu->flushed = 1;
        return;
    }
    if (event->cmd == BD_OVERLAY_CLEAR || event->cmd == BD_OVERLAY_HIDE) {
        memset(menu->pixels, 0, menu->width * menu->height * sizeof(uint32_t));
        menu->visible = 0;
        return;
    }
    if (event->cmd != BD_OVERLAY_DRAW && event->cmd != BD_OVERLAY_WIPE) return;
    if (event->x + event->w > menu->width || event->y + event->h > menu->height) {
        menu->invalid = 1;
        return;
    }
    const BD_PG_RLE_ELEM *run = event->img;
    if (event->cmd == BD_OVERLAY_DRAW && (!run || !event->palette)) return;
    for (unsigned y = 0; y < event->h; ++y) {
        uint32_t *row = menu->pixels + (event->y + y) * menu->width + event->x;
        if (event->cmd == BD_OVERLAY_WIPE) {
            memset(row, 0, sizeof(uint32_t) * event->w);
            continue;
        }
        /* libbluray 在完整的一行之后保留长度为零的换行标记。 */
        if (y && !run->len) ++run;
        for (unsigned x = 0; x < event->w; ++run) {
            if (!run->len || run->len > event->w - x || run->color > 255) {
                menu->invalid = 1;
                return;
            }
            uint32_t color = run->color == 255 ? 0 : menu_color(event->palette + run->color);
            for (unsigned i = 0; i < run->len; ++i) row[x++] = color;
            if (color >> 24) menu->visible = 1;
        }
    }
}

/** 先注销回调再回收图层，光盘由外层会话独占并在其后关闭。 */
void mp_disc_menu_close(MP_DISC_MENU *menu) {
    if (!menu) return;
    bd_register_overlay_proc(menu->disc, NULL, NULL);
    free(menu->pixels);
    free(menu);
}

/** 只允许纯 HDMV 标题，拒绝执行 BD-J、混合或受保护的光盘。 */
MP_DISC_MENU *mp_disc_menu_start(BLURAY *disc) {
    const BLURAY_DISC_INFO *info = bd_get_disc_info(disc);
    if (!info || info->no_menu_support || info->bdj_detected || info->num_bdj_titles ||
        !info->top_menu_supported || !info->top_menu || info->top_menu->bdj ||
        (info->first_play && info->first_play->bdj)) return NULL;
    MP_DISC_MENU *menu = calloc(1, sizeof(*menu));
    if (!menu) return NULL;
    menu->disc = disc;
    bd_register_overlay_proc(disc, menu, menu_overlay);
    if (!bd_play(disc) || !bd_menu_call(disc, -1)) {
        mp_disc_menu_close(menu);
        return NULL;
    }
    return menu;
}

/** 只在目标列表确实没有交互图层时移交正片播放，子菜单继续由导航引擎处理。 */
static int menu_movie(BLURAY *disc, uint32_t playlist) {
    BLURAY_TITLE_INFO *title = bd_get_playlist_info(disc, playlist, 0);
    if (!title) return 0;
    int movie = title->duration && title->clip_count && title->clips;
    for (unsigned i = 0; movie && i < title->clip_count; ++i) {
        if (title->clips[i].ig_stream_count) movie = 0;
    }
    bd_free_title_info(title);
    return movie;
}

/** 单步执行按键、鼠标选中或顶层菜单调用，限制每次导航的读盘量和空转次数。 */
int mp_disc_menu_step(MP_DISC_MENU *menu, int key, int x, int y, uint32_t *playlist) {
    BLURAY *disc = menu->disc;
    menu->flushed = 0;
    if (key == BD_VK_ROOT_MENU) {
        if (!bd_menu_call(disc, -1)) return -1;
    } else if (key == BD_VK_MOUSE_ACTIVATE) {
        if (x < 0 || y < 0 || (unsigned)x >= menu->width || (unsigned)y >= menu->height ||
            bd_mouse_select(disc, -1, (uint16_t)x, (uint16_t)y) <= 0) return 0;
        bd_user_input(disc, -1, BD_VK_MOUSE_ACTIVATE);
    } else if (key >= BD_VK_UP && key <= BD_VK_ENTER) {
        bd_user_input(disc, -1, (uint32_t)key);
    } else if (key != 0) return -1;
    int pending = key == BD_VK_MOUSE_ACTIVATE || key == BD_VK_ENTER;
    uint8_t data[6144 * 4];
    for (unsigned i = 0; !menu->invalid && i < 1024; ++i) {
        BD_EVENT event = {0};
        if (!bd_get_event(disc, &event)) {
            if (!pending && menu->flushed && menu->visible) return 0;
            if (!pending && key && key != BD_VK_ROOT_MENU && menu->visible && i > 0) return 0;
            pending = 0;
            int count = bd_read_ext(disc, data, sizeof(data), &event);
            if (count < 0) return -1;
            if (!count && !event.event) break;
        }
        if (event.event == BD_EVENT_PLAYLIST && key && key != BD_VK_ROOT_MENU &&
            event.param <= 99999 && menu_movie(disc, event.param)) {
            *playlist = event.param;
            return 1;
        }
        if (event.event == BD_EVENT_ERROR || event.event == BD_EVENT_READ_ERROR ||
            event.event == BD_EVENT_ENCRYPTED) return -1;
        if (event.event == BD_EVENT_STILL_TIME || event.event == BD_EVENT_IDLE) break;
    }
    return menu->visible && !menu->invalid ? 0 : -1;
}

/** 只借出当前同步步骤中的图层；下次调用或关闭后不可再取用。 */
const uint32_t *mp_disc_menu_frame(MP_DISC_MENU *menu, uint32_t *width, uint32_t *height) {
    *width = menu->width;
    *height = menu->height;
    return menu->visible && !menu->invalid ? menu->pixels : NULL;
}
