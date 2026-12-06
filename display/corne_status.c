#include <stdint.h>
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
#include <dt-bindings/zmk/modifiers.h>
#include <zmk/ble.h>
#include <zmk/endpoints.h>
#include <zmk/events/ble_active_profile_changed.h>
#include <zmk/events/endpoint_changed.h>
#include <zmk/events/keycode_state_changed.h>
#include <zmk/events/layer_state_changed.h>
#include <zmk/keymap.h>
#if IS_ENABLED(CONFIG_ZMK_HID_INDICATORS)
#include <zmk/events/hid_indicators_changed.h>
#include <zmk/hid_indicators.h>
#endif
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
/* Tux: eyes, beak, white belly and splayed feet. */
static const uint16_t tux[ICON_SIZE] = {
    0x0000, 0x03c0, 0x07e0, 0x0560, 0x06e0, 0x0460, 0x07d0, 0x0e38,
    0x0c18, 0x1c1c, 0x180c, 0x180c, 0x3c1c, 0x7c1e, 0xfe3f, 0x7c1e,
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
                pixel(x, 9 + y);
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

#endif

#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
/* Compact 3×5 glyphs for the layer and Caps Lock labels. */
static uint16_t glyph(char ch) {
    switch (ch) {
    case 'A': return 025755;
    case 'B': return 065656;
    case 'C': return 034443;
    case 'D': return 065556;
    case 'E': return 074647;
    case 'F': return 074644;
    case 'G': return 034553;
    case 'H': return 055755;
    case 'I': return 072227;
    case 'L': return 044447;
    case 'M': return 057555;
    case 'N': return 057755;
    case 'O': return 025552;
    case 'P': return 065644;
    case 'R': return 065655;
    case 'S': return 074717;
    case 'T': return 072222;
    case 'U': return 055557;
    case 'W': return 055775;
    default: return 0;
    }
}

static void draw_text(const char *text, int x, int y) {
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

static zmk_mod_flags_t modifier_keys(const struct zmk_keycode_state_changed *key) {
    if (!key || !is_mod(key->usage_page, key->keycode)) {
        return 0;
    }
    return BIT(key->keycode - HID_USAGE_KEY_KEYBOARD_LEFTCONTROL) | key->explicit_modifiers;
}

static zmk_mod_flags_t read_modifiers(const zmk_event_t *event) {
    /* The display listener serializes updates. Count multiple bindings to the same modifier. */
    static uint8_t held[8];
    const struct zmk_keycode_state_changed *key =
        event ? as_zmk_keycode_state_changed(event) : NULL;
    zmk_mod_flags_t changed = modifier_keys(key);
    zmk_mod_flags_t active = 0;

    for (int i = 0; i < ARRAY_SIZE(held); i++) {
        if (changed & BIT(i)) {
            if (key->state) {
                held[i]++;
            } else if (held[i] > 0) {
                held[i]--;
            }
        }
        if (held[i] > 0) {
            active |= BIT(i);
        }
    }
    return active;
}

static void draw_modifiers(zmk_mod_flags_t mods, bool usb_selected, uint8_t profile) {
    const char *alt = "ALT";
    const char *gui = "GUI";
    if (!usb_selected) {
        switch (profile) {
        case 0:
            alt = "OPT";
            gui = "CMD";
            break;
        case 1:
            gui = "WIN";
            break;
        case 2:
            gui = "SUP";
            break;
        }
    }
    if (mods & (MOD_LCTL | MOD_RCTL)) {
        draw_text("CTRL", 0, 28);
    }
    if (mods & (MOD_LSFT | MOD_RSFT)) {
        draw_text("SHFT", 17, 28);
    }
    if (mods & (MOD_LALT | MOD_RALT)) {
        draw_text(alt, 0, 34);
    }
    if (mods & (MOD_LGUI | MOD_RGUI)) {
        draw_text(gui, 17, 34);
    }
}

#endif

struct status {
    uint8_t battery;
    bool connected;
#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
    bool usb_selected;
    bool caps_lock;
    uint8_t profile;
    uint8_t layer;
    zmk_mod_flags_t mods;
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
    current.mods = read_modifiers(event);
#if IS_ENABLED(CONFIG_ZMK_HID_INDICATORS)
    /* Caps Lock is the second bit in the host HID LED report. */
    current.caps_lock = (zmk_hid_indicators_get_profile(endpoint) & BIT(1)) != 0;
#endif
#else
    current.connected = zmk_split_bt_peripheral_is_connected();
#endif
    return current;
}

static void redraw(struct status current) {
    memset(pixels + PALETTE_BYTES, 0, sizeof(pixels) - PALETTE_BYTES);

#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
    static const uint16_t *const profiles[] = {mac, windows, tux};
    const uint16_t *icon = current.profile < ARRAY_SIZE(profiles) ? profiles[current.profile]
                                                                 : generic;
    draw_host_icon(current.usb_selected ? usb : icon, current.usb_selected || current.connected);

    static const char *const layers[] = {"BASE", "LOW", "UP", "FN"};
    if (current.layer < ARRAY_SIZE(layers)) {
        draw_text(layers[current.layer], 17, 14);
    }
    if (current.caps_lock) {
        draw_text("CAPS", 17, 22);
    }
    draw_modifiers(current.mods, current.usb_selected, current.profile);
#else
    draw_split_icon(current.connected);
#endif

    unsigned int level = MIN(current.battery, 100);
    const int battery_top = HEIGHT - 8;
    rect(6, battery_top, 18, 1);
    rect(6, battery_top + 7, 18, 1);
    rect(6, battery_top + 1, 1, 6);
    rect(23, battery_top + 1, 1, 6);
    rect(24, battery_top + 2, 2, 4);
    rect(8, battery_top + 2, (level * 14 + 50) / 100, 4);

    lv_img_cache_invalidate_src(&bitmap);
    lv_obj_invalidate(image);
}

ZMK_DISPLAY_WIDGET_LISTENER(corne_display, struct status, redraw, read_status)
ZMK_SUBSCRIPTION(corne_display, zmk_battery_state_changed);
#if IS_ENABLED(CONFIG_ZMK_SPLIT_ROLE_CENTRAL)
ZMK_SUBSCRIPTION(corne_display, zmk_ble_active_profile_changed);
ZMK_SUBSCRIPTION(corne_display, zmk_endpoint_changed);
ZMK_SUBSCRIPTION(corne_display, zmk_layer_state_changed);
static int corne_modifier_event(const zmk_event_t *event) {
    if (modifier_keys(as_zmk_keycode_state_changed(event))) {
        return corne_display_cb(event);
    }
    return ZMK_EV_EVENT_BUBBLE;
}
ZMK_LISTENER(corne_modifiers, corne_modifier_event);
ZMK_SUBSCRIPTION(corne_modifiers, zmk_keycode_state_changed);
#if IS_ENABLED(CONFIG_ZMK_HID_INDICATORS)
ZMK_SUBSCRIPTION(corne_display, zmk_hid_indicators_changed);
#endif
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
