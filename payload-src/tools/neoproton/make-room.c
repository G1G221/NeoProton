/* make-room: just before a game starts, claim memory step by step so that macOS compresses, drops or swaps out
 * what idle apps hold, then free all of it for the game. macOS offers no way to rank processes for this without
 * admin rights, but it always packs away the memory that was not used for the longest time first.
 * Stops at the first sign of memory pressure, at 512 MB of new swap, or after 8 s. NEO_ROOM=0 turns it off.
 * Build: clang -O2 make-room.c -o make-room */
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/sysctl.h>

static int level(void) { int v = 4; size_t n = sizeof v; sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &n, NULL, 0); return v; }
static double swap_mb(void) { struct xsw_usage x = {0}; size_t n = sizeof x; sysctlbyname("vm.swapusage", &x, &n, NULL, 0); return x.xsu_used / 1048576.0; }
static void ram(double *freemb, double *apps) {
    vm_statistics64_data_t v = {0}; mach_msg_type_number_t c = HOST_VM_INFO64_COUNT;
    host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&v, &c);
    double p = getpagesize() / 1048576.0;
    *freemb = v.free_count * p; *apps = v.internal_page_count * p;
}
int main(void) {
    enum { MAXN = 512 }; static char *m[MAXN];
    const size_t step = 64u << 20;
    uint64_t total = 0; size_t sz = sizeof total; sysctlbyname("hw.memsize", &total, &sz, NULL, 0);
    double f0, a0, f1, a1, s0 = swap_mb(); ram(&f0, &a0);
    if (level() > 1 || f0 > total / 1048576.0 * 0.3 || s0 > 3000) { printf("memory left as it is (free %.0f MB, swap %.0f MB)\n", f0, s0); return 0; }
    size_t max = total * 2 / 5; int n = 0; time_t t0 = time(NULL);
    while ((n + 1) * step <= max && n < MAXN && time(NULL) - t0 < 8) {
        char *q = mmap(NULL, step, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (q == MAP_FAILED) break;
        arc4random_buf(q, step);   /* random: this memory itself cannot be compressed */
        m[n++] = q; usleep(40000);
        if (level() > 1 || swap_mb() - s0 > 512) break;
    }
    for (int i = 0; i < n; i++) munmap(m[i], step);
    usleep(300000); ram(&f1, &a1);
    printf("made room: free %.0f -> %.0f MB, other apps %.0f -> %.0f MB, %lds\n", f0, f1, a0, a1, (long)(time(NULL) - t0));
    return 0;
}
