/*
 * lockstat (macOS): measure pthread mutex wait time of a process.
 *
 * The macOS version of lockstat.c (same measurement, same JSON output). It is
 * loaded with DYLD_INSERT_LIBRARIES and replaces pthread_mutex_lock through
 * dyld interposing: every call to pthread_mutex_lock from db_bench, libc++ or
 * any other library goes to lockstat_mutex_lock below, while the calls made
 * inside this library reach the real function.
 *
 * The uncontended path is a trylock that succeeds (the same atomic operation
 * the real lock would do first) plus a per-thread counter increment. Only when
 * trylock fails is the blocking lock timed. Counters live in per-thread,
 * cache-line-padded slots, so the instrumentation adds no shared-cache-line
 * traffic. A thread gets its slot at its first mutex lock, so slots are in
 * order of thread start; in a "readrandom,...,readrandom" run the last T slots
 * are the T reader threads of the measured phase (see analysis/parse_runs.py).
 *
 * At exit the totals and the per-thread counters are written as JSON to
 * $LOCKSTAT_OUT:
 *   {"acquisitions": N, "contended": N, "wait_ns": N, "max_wait_ns": N,
 *    "threads_seen": K, "slots": [[acquisitions, contended, wait_ns], ...]}
 *
 * build: cc -O2 -Wall -dynamiclib -o liblockstat.dylib lockstat_macos.c
 * use:   env DYLD_INSERT_LIBRARIES=$PWD/liblockstat.dylib LOCKSTAT_OUT=out.json ./db_bench ...
 */
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define MAX_SLOTS 4096

struct slot {
  uint64_t acquisitions;
  uint64_t contended;
  uint64_t wait_ns;
  uint64_t max_wait_ns;
  char pad[128 - 4 * sizeof(uint64_t)]; /* Apple Silicon cache lines are 128 bytes */
} __attribute__((aligned(128)));

static struct slot slots[MAX_SLOTS];
static struct slot overflow_slot; /* shared fallback, only if > MAX_SLOTS threads */
static unsigned next_slot;        /* atomic */
/* The thread's slot is kept in a pthread key rather than a __thread variable:
 * on macOS the first access to a __thread variable of a dylib allocates memory,
 * and anything that locks a mutex inside this function would recurse into it.
 * pthread_getspecific/setspecific neither allocate nor lock. */
static pthread_key_t slot_key;
static int initialized;

__attribute__((constructor)) static void lockstat_init(void) {
  if (pthread_key_create(&slot_key, NULL) == 0) initialized = 1;
}

static struct slot *get_slot(void) {
  struct slot *s = (struct slot *)pthread_getspecific(slot_key);
  if (__builtin_expect(s == NULL, 0)) {
    unsigned i = __atomic_fetch_add(&next_slot, 1, __ATOMIC_RELAXED);
    s = i < MAX_SLOTS ? &slots[i] : &overflow_slot;
    pthread_setspecific(slot_key, s);
  }
  return s;
}

static inline uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static int lockstat_mutex_lock(pthread_mutex_t *m) {
  if (__builtin_expect(!initialized, 0)) return pthread_mutex_lock(m); /* before our constructor */
  struct slot *s = get_slot();
  int r = pthread_mutex_trylock(m);
  if (r == 0) {
    s->acquisitions++;
    return 0;
  }
  if (r != EBUSY) return pthread_mutex_lock(m); /* e.g. error checking: defer to libc */
  uint64_t t0 = now_ns();
  r = pthread_mutex_lock(m); /* calls inside this library are not interposed */
  uint64_t w = now_ns() - t0;
  s->acquisitions++;
  s->contended++;
  s->wait_ns += w;
  if (w > s->max_wait_ns) s->max_wait_ns = w;
  return r;
}

/* dyld interposing: {replacement, replacee} pairs in the __DATA,__interpose section. */
__attribute__((used)) static const struct {
  const void *replacement;
  const void *replacee;
} interpose_pthread_mutex_lock __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&lockstat_mutex_lock, (const void *)(uintptr_t)&pthread_mutex_lock};

__attribute__((destructor)) static void lockstat_report(void) {
  const char *path = getenv("LOCKSTAT_OUT");
  if (!path) return;
  uint64_t acq = 0, cont = 0, wait = 0, maxw = 0;
  unsigned n = __atomic_load_n(&next_slot, __ATOMIC_RELAXED);
  if (n > MAX_SLOTS) n = MAX_SLOTS;
  for (unsigned i = 0; i < n; i++) {
    acq += slots[i].acquisitions;
    cont += slots[i].contended;
    wait += slots[i].wait_ns;
    if (slots[i].max_wait_ns > maxw) maxw = slots[i].max_wait_ns;
  }
  acq += overflow_slot.acquisitions;
  cont += overflow_slot.contended;
  wait += overflow_slot.wait_ns;
  FILE *f = fopen(path, "w");
  if (!f) return;
  fprintf(f,
          "{\"acquisitions\": %llu, \"contended\": %llu, \"wait_ns\": %llu, "
          "\"max_wait_ns\": %llu, \"threads_seen\": %u, \"slots\": [",
          (unsigned long long)acq, (unsigned long long)cont, (unsigned long long)wait,
          (unsigned long long)maxw, __atomic_load_n(&next_slot, __ATOMIC_RELAXED));
  for (unsigned i = 0; i < n; i++) {
    fprintf(f, "%s[%llu, %llu, %llu]", i ? ", " : "", (unsigned long long)slots[i].acquisitions,
            (unsigned long long)slots[i].contended, (unsigned long long)slots[i].wait_ns);
  }
  fprintf(f, "]}\n");
  fclose(f);
}
