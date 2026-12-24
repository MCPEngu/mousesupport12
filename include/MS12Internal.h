#ifndef MS12_INTERNAL_H
#define MS12_INTERNAL_H

#import <Foundation/Foundation.h>
#include <syslog.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <time.h>
#include <stdio.h>
#include <string.h>
#include <os/lock.h>

static os_unfair_lock gMS12LogLock = OS_UNFAIR_LOCK_INIT;
static int gMS12LogFd = -1;
static uint32_t gMS12LogWriteCount = 0;

static inline void MS12LogImpl(const char *component, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    const char *msgUtf8 = msg ? [msg UTF8String] : "";
    if (!msgUtf8) msgUtf8 = "";

    syslog(LOG_NOTICE, "[MS12:%s] %s", component, msgUtf8);

    time_t now = time(NULL);
    struct tm tmNow;
    char tsBuf[32];
    if (localtime_r(&now, &tmNow) != NULL) {
        strftime(tsBuf, sizeof(tsBuf), "%Y-%m-%d %H:%M:%S", &tmNow);
    } else {
        snprintf(tsBuf, sizeof(tsBuf), "0000-00-00 00:00:00");
    }

    char buf[1024];
    int n = snprintf(buf, sizeof(buf), "[%s] [MS12:%s pid=%d] %s\n",
                     tsBuf, component, (int)getpid(), msgUtf8);
    if (n <= 0) {
        return;
    }
    size_t writeLen = (size_t)n;
    if (writeLen >= sizeof(buf)) {
        writeLen = sizeof(buf) - 1;
        buf[writeLen - 1] = '\n';
    }

    os_unfair_lock_lock(&gMS12LogLock);
    for (int attempt = 0; attempt < 2; attempt++) {
        bool justOpened = false;
        if (gMS12LogFd < 0) {
            gMS12LogFd = open("/var/tmp/ms12.log", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666);
            justOpened = true;
        }
        if (gMS12LogFd < 0) {
            break;
        }

        if (justOpened || (gMS12LogWriteCount & 63U) == 0U) {
            struct stat st;
            if (fstat(gMS12LogFd, &st) == 0) {
                if ((st.st_mode & 0666) != 0666) {
                    (void)fchmod(gMS12LogFd, 0666);
                }
                if (st.st_size > (256 * 1024)) {
                    (void)ftruncate(gMS12LogFd, 0);
                }
            }
        }

        if (write(gMS12LogFd, buf, writeLen) >= 0) {
            gMS12LogWriteCount++;
            break;
        }

        close(gMS12LogFd);
        gMS12LogFd = -1;
    }
    os_unfair_lock_unlock(&gMS12LogLock);
}

#define MS12Log(comp, fmt, ...) MS12LogImpl(comp, fmt, ##__VA_ARGS__)

#endif /* MS12_INTERNAL_H */
