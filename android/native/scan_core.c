/* TB Scan — ядро сканування через SANE (genesys) для Android.
 * Використовується з JNI (tbscan_jni.c) і з тестової програми на ПК. */
#include "scan_core.h"

#include <sane/sane.h>
#include <sane/saneopts.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void set_err(char *err, size_t errlen, const char *fmt, const char *a, const char *b)
{
    if (!err || !errlen) return;
    snprintf(err, errlen, fmt, a ? a : "", b ? b : "");
}

static int find_option(SANE_Handle h, const char *name)
{
    SANE_Int count = 0;
    if (sane_control_option(h, 0, SANE_ACTION_GET_VALUE, &count, NULL) != SANE_STATUS_GOOD)
        return -1;
    for (SANE_Int i = 1; i < count; i++) {
        const SANE_Option_Descriptor *d = sane_get_option_descriptor(h, i);
        if (d && d->name && strcmp(d->name, name) == 0) return i;
    }
    return -1;
}

static void set_string(SANE_Handle h, const char *name, const char *value, FILE *log)
{
    int i = find_option(h, name);
    if (i < 0) { if (log) fprintf(log, "option %s not found\n", name); return; }
    char buf[64];
    snprintf(buf, sizeof buf, "%s", value);
    SANE_Status st = sane_control_option(h, i, SANE_ACTION_SET_VALUE, buf, NULL);
    if (log) fprintf(log, "set %s=%s -> %s\n", name, value, sane_strstatus(st));
}

static void set_number(SANE_Handle h, const char *name, int value, FILE *log)
{
    int i = find_option(h, name);
    if (i < 0) { if (log) fprintf(log, "option %s not found\n", name); return; }
    const SANE_Option_Descriptor *d = sane_get_option_descriptor(h, i);
    SANE_Word w = (d && d->type == SANE_TYPE_FIXED) ? SANE_FIX(value) : value;
    SANE_Status st = sane_control_option(h, i, SANE_ACTION_SET_VALUE, &w, NULL);
    if (log) fprintf(log, "set %s=%d -> %s\n", name, value, sane_strstatus(st));
}

int tbscan_scan(int usb_fd, const char *out_path, int dpi, int color,
                const char *config_dir, const char *home_dir,
                char *err, size_t errlen)
{
    char fdbuf[16];
    snprintf(fdbuf, sizeof fdbuf, "%d", usb_fd);
    if (usb_fd >= 0) setenv("SANE_USB_ANDROID_FD", fdbuf, 1);
    else unsetenv("SANE_USB_ANDROID_FD");
    if (config_dir) setenv("SANE_CONFIG_DIR", config_dir, 1);
    if (home_dir) { setenv("HOME", home_dir, 1); setenv("TMPDIR", home_dir, 1); }

    FILE *log = stderr;
    int rc = 1;
    SANE_Handle h = NULL;
    unsigned char *data = NULL;
    SANE_Int version = 0;

    SANE_Status st = sane_init(&version, NULL);
    if (st != SANE_STATUS_GOOD) {
        set_err(err, errlen, "sane_init: %s%s", sane_strstatus(st), NULL);
        return 1;
    }

    const SANE_Device **list = NULL;
    st = sane_get_devices(&list, SANE_TRUE);
    if (st != SANE_STATUS_GOOD || !list || !list[0]) {
        set_err(err, errlen, "Сканер не знайдено драйвером (%s)%s",
                st != SANE_STATUS_GOOD ? sane_strstatus(st) : "0 пристроїв", NULL);
        goto out;
    }
    fprintf(log, "device: %s (%s %s)\n", list[0]->name, list[0]->vendor, list[0]->model);

    st = sane_open(list[0]->name, &h);
    if (st != SANE_STATUS_GOOD) {
        set_err(err, errlen, "Не вдалося відкрити сканер: %s%s", sane_strstatus(st), NULL);
        h = NULL;
        goto out;
    }

    set_string(h, SANE_NAME_SCAN_MODE, color ? SANE_VALUE_SCAN_MODE_COLOR : SANE_VALUE_SCAN_MODE_GRAY, log);
    set_number(h, SANE_NAME_SCAN_RESOLUTION, dpi, log);

    st = sane_start(h);
    if (st != SANE_STATUS_GOOD) {
        set_err(err, errlen, "Помилка старту сканування: %s%s", sane_strstatus(st), NULL);
        goto out;
    }

    SANE_Parameters p;
    st = sane_get_parameters(h, &p);
    if (st != SANE_STATUS_GOOD) {
        set_err(err, errlen, "sane_get_parameters: %s%s", sane_strstatus(st), NULL);
        goto out;
    }
    fprintf(log, "params: format=%d depth=%d ppl=%d bpl=%d lines=%d\n",
            p.format, p.depth, p.pixels_per_line, p.bytes_per_line, p.lines);
    if (p.depth != 8 || (p.format != SANE_FRAME_RGB && p.format != SANE_FRAME_GRAY)) {
        set_err(err, errlen, "Непідтримуваний формат даних сканера%s%s", NULL, NULL);
        goto out;
    }

    size_t cap = (p.lines > 0 ? (size_t)p.lines : 1000) * (size_t)p.bytes_per_line;
    size_t len = 0;
    data = malloc(cap);
    if (!data) { set_err(err, errlen, "Недостатньо пам'яті%s%s", NULL, NULL); goto out; }

    for (;;) {
        if (cap - len < 65536) {
            size_t ncap = cap * 2;
            unsigned char *nd = realloc(data, ncap);
            if (!nd) { set_err(err, errlen, "Недостатньо пам'яті%s%s", NULL, NULL); goto out; }
            data = nd; cap = ncap;
        }
        SANE_Int got = 0;
        st = sane_read(h, data + len, (SANE_Int)(cap - len > 1 << 20 ? 1 << 20 : cap - len), &got);
        if (st == SANE_STATUS_EOF) break;
        if (st != SANE_STATUS_GOOD) {
            set_err(err, errlen, "Помилка читання зі сканера: %s%s", sane_strstatus(st), NULL);
            goto out;
        }
        len += (size_t)got;
    }

    int lines = (int)(len / (size_t)p.bytes_per_line);
    if (lines <= 0) { set_err(err, errlen, "Сканер не передав даних%s%s", NULL, NULL); goto out; }

    FILE *f = fopen(out_path, "wb");
    if (!f) { set_err(err, errlen, "Не вдалося записати файл %s%s", out_path, NULL); goto out; }
    fprintf(f, "%s\n%d %d\n255\n", p.format == SANE_FRAME_RGB ? "P6" : "P5", p.pixels_per_line, lines);
    for (int y = 0; y < lines; y++) {
        size_t row = (size_t)p.pixels_per_line * (p.format == SANE_FRAME_RGB ? 3 : 1);
        fwrite(data + (size_t)y * (size_t)p.bytes_per_line, 1, row, f);
    }
    fclose(f);
    fprintf(log, "saved %d lines to %s\n", lines, out_path);
    rc = 0;

out:
    if (h) { sane_cancel(h); sane_close(h); }
    sane_exit();
    free(data);
    fflush(log);
    return rc;
}
