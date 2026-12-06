#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include <zephyr/devicetree.h>
#include <zephyr/kernel.h>
#include <lvgl.h>
#include <zmk/battery.h>
#include <zmk/display.h>
#include <zmk/display/status_screen.h>
#include <zmk/event_manager.h>
#include <zmk/events/battery_state_changed.h>

#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
#include <zmk/ble.h>
#include <zmk/endpoints.h>
#include <zmk/events/ble_active_profile_changed.h>
#include <zmk/events/endpoint_changed.h>
#include <zmk/events/layer_state_changed.h>
#include <zmk/keymap.h>
#else
#include <zmk/events/split_peripheral_status_changed.h>
#include <zmk/split/bluetooth/peripheral.h>
#endif

enum {
    WIDTH = 32,
    HEIGHT = 128,
    PALETTE_BYTES = 8,
    ICON_SIZE = 16,
    BACKGROUND = DT_PROP_OR(DT_CHOSEN(zephyr_display), inversion_on, 0) ? 255 : 0,
    FOREGROUND = 255 - BACKGROUND,
};

/* BGRA palette. Account for the SSD1306's hardware inversion to keep unlit pixels dark. */
static uint8_t pixels[PALETTE_BYTES + WIDTH * HEIGHT / 8] = {
    BACKGROUND, BACKGROUND, BACKGROUND, 255, FOREGROUND, FOREGROUND, FOREGROUND, 255,
};
static const lv_img_dsc_t bitmap = {
    .header = {.cf = LV_IMG_CF_INDEXED_1BIT, .w = HEIGHT, .h = WIDTH},
    .data_size = sizeof(pixels),
    .data = pixels,
};
static lv_obj_t *image;

static void pixel(int x, int y) {
    /* Rotate portrait coordinates into the SSD1306's landscape buffer. */
    int column = HEIGHT - 1 - y;
    int row = x;
    pixels[PALETTE_BYTES + row * (HEIGHT / 8) + column / 8] |= 0x80 >> (column % 8);
}

static void rect(int x, int y, int width, int height) {
    for (int row = 0; row < height; row++) {
        for (int column = 0; column < width; column++) {
            pixel(x + column, y + row);
        }
    }
}

#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
/* Profile order matches BT_SEL in config/corne.keymap (Mac, Windows, Linux). */
static const uint16_t mac[ICON_SIZE] = {
    0x0000, 0x0060, 0x00e0, 0x01c0, 0x0080, 0x3e78, 0x7ffc, 0x7ff8,
    0xfff0, 0xfff0, 0xfff8, 0x7ffc, 0x7ffc, 0x3ff8, 0x1e70, 0x0000,
};
static const uint16_t windows[ICON_SIZE] = {
    0x0000, 0x003e, 0x0f7e, 0x7f7e, 0x7f7e, 0x7f7e, 0x7f7e, 0x0000,
    0x7f7e, 0x7f7e, 0x7f7e, 0x7f7e, 0x7f7e, 0x0f7e, 0x003e, 0x0000,
};
static const uint16_t linux_icon[ICON_SIZE] = {
    0x0000, 0x03c0, 0x07e0, 0x0660, 0x07e0, 0x03c0, 0x07e0, 0x0e70,
    0x1c38, 0x383c, 0x381c, 0x381c, 0x1c38, 0x3ffc, 0x7e7e, 0x0000,
};
static const uint16_t generic[ICON_SIZE] = {
    0x0000, 0x3ffc, 0x7ffe, 0x7ffe, 0x7ffe, 0x7ffe, 0x7ffe, 0x7ffe,
    0x7ffe, 0x7ffe, 0x7ffe, 0x3ffc, 0x0180, 0x0180, 0x07e0, 0x0000,
};
static const uint16_t usb[ICON_SIZE] = {
    0x0180, 0x03c0, 0x07e0, 0x0180, 0x0180, 0x1980, 0x1986, 0x0d86,
    0x078c, 0x0198, 0x01f0, 0x0180, 0x0180, 0x03c0, 0x03c0, 0x0000,
};

static void draw_host_icon(const uint16_t *icon, bool connected) {
    for (int y = 0; y < ICON_SIZE; y++) {
        uint16_t row = icon[y];
        if (!connected) {
            uint16_t above = y > 0 ? icon[y - 1] : 0;
            uint16_t below = y < ICON_SIZE - 1 ? icon[y + 1] : 0;
            row &= ~((row << 1) & (row >> 1) & above & below);
        }
        for (int x = 0; x < ICON_SIZE; x++) {
            if (row & (0x8000 >> x)) {
                pixel(8 + x, 9 + y);
            }
        }
    }
}
#else
static void draw_split_icon(bool connected) {
    rect(8, 13, 7, 2);
    rect(8, 20, 7, 2);
    rect(8, 15, 2, 5);
    rect(17, 13, 7, 2);
    rect(17, 20, 7, 2);
    rect(22, 15, 2, 5);
    if (connected) {
        rect(12, 17, 8, 2);
    } else {
        rect(13, 15, 2, 5);
        rect(17, 15, 2, 5);
    }
}

static void draw_corne(void) {
    /* Tiny split keyboard silhouette. */
    for (int row = 0; row < 3; row++) {
        for (int column = 0; column < 4; column++) {
            int y = 55 + row * 4 + (column > 0 ? 0 : 2);
            rect(5 + column * 3, y, 2, 3);
            rect(25 - column * 3, y, 2, 3);
        }
    }
    rect(12, 68, 4, 3);
    rect(17, 68, 4, 3);
}
#endif

/* Compact 3×5 glyphs for the battery percentage and layer names. */
static uint16_t glyph(char ch) {
    static const uint16_t digits[] = {
        075557, 026227, 071747, 071717, 055711, 074717, 074757, 071111, 075757, 075717,
    };
    if (ch >= '0' && ch <= '9') {
        return digits[ch - '0'];
    }
    switch (ch) {
    case '%': return 051245;
    case 'A': return 025755;
    case 'B': return 065656;
    case 'E': return 074647;
    case 'F': return 074644;
    case 'I': return 072227;
    case 'L': return 044447;
    case 'N': return 057755;
    case 'O': return 025552;
    case 'R': return 065655;
    case 'S': return 074717;
    case 'W': return 055775;
    default: return 0;
    }
}

static void draw_text(const char *text, int y) {
    int x = (WIDTH + 1 - 4 * (int)strlen(text)) / 2;
    for (; *text; text++, x += 4) {
        uint16_t bits = glyph(*text);
        for (int row = 0; row < 5; row++) {
            for (int column = 0; column < 3; column++) {
                if (bits & (1 << (14 - row * 3 - column))) {
                    pixel(x + column, y + row);
                }
            }
        }
    }
}

struct status {
    uint8_t battery;
    bool connected;
#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
    bool usb_selected;
    uint8_t profile;
    uint8_t layer;
#endif
};

static struct status read_status(const zmk_event_t *event) {
    const struct zmk_battery_state_changed *battery =
        event ? as_zmk_battery_state_changed(event) : NULL;
    struct status current = {
        .battery = battery ? battery->state_of_charge : zmk_battery_state_of_charge(),
    };
#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
    struct zmk_endpoint_instance endpoint = zmk_endpoints_selected();
    current.usb_selected = endpoint.transport == ZMK_TRANSPORT_USB;
    if (!current.usb_selected) {
        current.profile = endpoint.ble.profile_index;
        current.connected = zmk_ble_active_profile_is_connected();
    }
    current.layer = zmk_keymap_highest_layer_active();
#else
    current.connected = zmk_split_bt_peripheral_is_connected();
#endif
    return current;
}

static void redraw(struct status current) {
    memset(pixels + PALETTE_BYTES, 0, sizeof(pixels) - PALETTE_BYTES);

#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
    static const uint16_t *const profiles[] = {mac, windows, linux_icon};
    const uint16_t *icon = current.profile < ARRAY_SIZE(profiles) ? profiles[current.profile]
                                                                 : generic;
    draw_host_icon(current.usb_selected ? usb : icon, current.usb_selected || current.connected);

    static const char *const layers[] = {"BASE", "LOWER", "RAISE", "FN"};
    if (current.layer < ARRAY_SIZE(layers)) {
        draw_text(layers[current.layer], 58);
    }
#else
    draw_split_icon(current.connected);
    draw_corne();
#endif

    unsigned int level = MIN(current.battery, 100);
    rect(6, 103, 18, 1);
    rect(6, 110, 18, 1);
    rect(6, 104, 1, 6);
    rect(23, 104, 1, 6);
    rect(24, 105, 2, 4);
    rect(8, 105, (level * 14 + 50) / 100, 4);
    char percent[5];
    snprintf(percent, sizeof(percent), "%u%%", level);
    draw_text(percent, 116);

    lv_img_cache_invalidate_src(&bitmap);
    lv_obj_invalidate(image);
}

ZMK_DISPLAY_WIDGET_LISTENER(corne_display, struct status, redraw, read_status)
ZMK_SUBSCRIPTION(corne_display, zmk_battery_state_changed);
#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
ZMK_SUBSCRIPTION(corne_display, zmk_ble_active_profile_changed);
ZMK_SUBSCRIPTION(corne_display, zmk_endpoint_changed);
ZMK_SUBSCRIPTION(corne_display, zmk_layer_state_changed);
#else
ZMK_SUBSCRIPTION(corne_display, zmk_split_peripheral_status_changed);
#endif

lv_obj_t *zmk_display_status_screen(void) {
    lv_obj_t *screen = lv_obj_create(NULL);
    lv_obj_set_style_pad_all(screen, 0, LV_PART_MAIN);
    image = lv_img_create(screen);
    lv_img_set_src(image, &bitmap);
    lv_obj_center(image);
    corne_display_init();
    return screen;
}
