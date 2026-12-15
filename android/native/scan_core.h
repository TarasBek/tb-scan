#ifndef TBSCAN_SCAN_CORE_H
#define TBSCAN_SCAN_CORE_H
#include <stddef.h>

/* Сканує одну сторінку у файл PNM (P6 колір / P5 сірий).
 * usb_fd: дескриптор з Android UsbDeviceConnection (або -1 на ПК).
 * Повертає 0 при успіху, інакше текст помилки в err. */
int tbscan_scan(int usb_fd, const char *out_path, int dpi, int color,
                const char *config_dir, const char *home_dir,
                char *err, size_t errlen);

#endif
