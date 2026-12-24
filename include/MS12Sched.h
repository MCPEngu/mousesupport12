#ifndef MS12_SCHED_H
#define MS12_SCHED_H

#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/thread_policy.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdbool.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef MS12_DISPATCH_RETURNS_RETAINED
#ifdef DISPATCH_RETURNS_RETAINED
#define MS12_DISPATCH_RETURNS_RETAINED DISPATCH_RETURNS_RETAINED
#elif defined(OS_OBJECT_RETURNS_RETAINED)
#define MS12_DISPATCH_RETURNS_RETAINED OS_OBJECT_RETURNS_RETAINED
#else
#define MS12_DISPATCH_RETURNS_RETAINED
#endif
#endif

extern MS12_DISPATCH_RETURNS_RETAINED dispatch_queue_t dispatch_pthread_root_queue_create(
    const char *label,
    unsigned long flags,
    const pthread_attr_t *attr,
    dispatch_block_t configure);

#ifdef __cplusplus
}
#endif

static inline int MS12PromoteCurrentThreadFixedPriority(int prio) {
    struct sched_param sp;
    memset(&sp, 0, sizeof(sp));
    sp.sched_priority = prio;
    (void)pthread_setschedparam(pthread_self(), SCHED_RR, &sp);

    mach_port_t th = mach_thread_self();
    if (th != MACH_PORT_NULL) {
        thread_extended_policy_data_t ext = { .timeshare = FALSE };
        (void)thread_policy_set(th, THREAD_EXTENDED_POLICY, (thread_policy_t)&ext, THREAD_EXTENDED_POLICY_COUNT);
        mach_port_deallocate(mach_task_self(), th);
    }

    int curPol = 0;
    struct sched_param curSp;
    memset(&curSp, 0, sizeof(curSp));
    if (pthread_getschedparam(pthread_self(), &curPol, &curSp) == 0) {
        return curSp.sched_priority;
    }
    return -1;
}

static inline dispatch_queue_t MS12CreateFixedPriorityRootQueue(const char *label, int prio) {
    pthread_attr_t attr;
    if (pthread_attr_init(&attr) != 0) {
        return NULL;
    }
    struct sched_param sp;
    memset(&sp, 0, sizeof(sp));
    sp.sched_priority = prio;
    (void)pthread_attr_setschedpolicy(&attr, SCHED_RR);
    (void)pthread_attr_setschedparam(&attr, &sp);
    (void)pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED);
    dispatch_queue_t rootQ = dispatch_pthread_root_queue_create(label, 0, &attr, NULL);
    pthread_attr_destroy(&attr);
    return rootQ;
}

static inline dispatch_queue_t MS12CreateFixedPrioritySerialQueue(const char *label, int prio) {
    dispatch_queue_t rootQ = MS12CreateFixedPriorityRootQueue(label, prio);
    if (rootQ != NULL) {
        dispatch_queue_t serQ = dispatch_queue_create_with_target(label, DISPATCH_QUEUE_SERIAL, rootQ);
        if (serQ != NULL) {
            return serQ;
        }
    }
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    return dispatch_queue_create(label, attr);
}

#endif /* MS12_SCHED_H */
