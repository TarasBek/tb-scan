/* Перевірка на ПК: зібрати з libsane.a і запустити без сканера. */
#include "scan_core.h"
#include <stdio.h>

int main(int argc, char **argv)
{
    char err[512] = "";
    const char *conf = argc > 1 ? argv[1] : ".";
    int rc = tbscan_scan(-1, "/tmp/tbscan-test.pnm", 150, 1, conf, "/tmp", err, sizeof err);
    printf("rc=%d err=%s\n", rc, err);
    return 0;
}
