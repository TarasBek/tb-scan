#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include "scan_core.h"

JNIEXPORT jstring JNICALL
Java_at_tbtransport_tbscan_NativeScanner_scan(JNIEnv *env, jclass cls,
                                              jint fd, jstring jout, jint dpi, jboolean color,
                                              jstring jconf, jstring jhome, jstring jlog)
{
    (void) cls;
    const char *out = (*env)->GetStringUTFChars(env, jout, NULL);
    const char *conf = (*env)->GetStringUTFChars(env, jconf, NULL);
    const char *home = (*env)->GetStringUTFChars(env, jhome, NULL);
    const char *logp = (*env)->GetStringUTFChars(env, jlog, NULL);

    /* журнал драйвера (stderr) у файл, щоб його можна було показати */
    if (freopen(logp, "w", stderr)) setvbuf(stderr, NULL, _IOLBF, 0);
    setenv("SANE_DEBUG_DLL", "3", 1);
    setenv("SANE_DEBUG_SANEI_USB", "4", 1);
    setenv("SANE_DEBUG_GENESYS", "3", 1);

    char err[512] = "";
    int rc = tbscan_scan(fd, out, dpi, color ? 1 : 0, conf, home, err, sizeof err);
    fflush(stderr);

    (*env)->ReleaseStringUTFChars(env, jout, out);
    (*env)->ReleaseStringUTFChars(env, jconf, conf);
    (*env)->ReleaseStringUTFChars(env, jhome, home);
    (*env)->ReleaseStringUTFChars(env, jlog, logp);

    if (rc == 0) return NULL;
    return (*env)->NewStringUTF(env, err[0] ? err : "Невідома помилка");
}
