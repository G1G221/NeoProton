// NeoHUD sensors: SMC temperatures (A18 Pro aware), CPU/GPU usage, RAM, swap.
// A18 Pro (Mac17,5) SMC keys: CPU = Tp** (Tpx0..Tpx3 are summary keys), GPU = Tg**.
#include "sensors.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <math.h>
#include <string.h>

typedef struct { char major, minor, build, reserved[1]; UInt16 release; } SMCVers;
typedef struct { UInt16 version, length; UInt32 cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { UInt32 dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    UInt32 key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo;
    char result, status, data8; UInt32 data32; char bytes[32];
} SMCData;

static io_connect_t smc;
#define MAXK 96
static UInt32 cpuKeys[MAXK], gpuKeys[MAXK];
static SMCKeyInfo cpuInfo[MAXK], gpuInfo[MAXK];
static int nCpu, nGpu;

static int smc_call(SMCData *in, SMCData *out) {
    size_t o = sizeof(SMCData);
    return IOConnectCallStructMethod(smc, 2, in, sizeof(SMCData), out, &o);
}
static UInt32 k2u(const char *k) { return ((UInt32)k[0]<<24)|((UInt32)k[1]<<16)|((UInt32)k[2]<<8)|(UInt32)k[3]; }

static int smc_info(UInt32 key, SMCKeyInfo *ki) {
    SMCData in = {0}, out = {0};
    in.key = key; in.data8 = 9;
    if (smc_call(&in, &out) || out.result) return -1;
    *ki = out.keyInfo; return 0;
}
static double smc_float(UInt32 key, SMCKeyInfo ki) {
    SMCData in = {0}, out = {0};
    in.key = key; in.keyInfo = ki; in.data8 = 5;
    if (smc_call(&in, &out) || out.result) return NAN;
    float f; memcpy(&f, out.bytes, 4);
    if (!(f > 1 && f < 150)) return NAN;
    return f;
}

int nh_init(void) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s || IOServiceOpen(s, mach_task_self(), 0, &smc)) return 0;
    IOObjectRelease(s);
    SMCData in = {0}, out = {0};
    SMCKeyInfo ki;
    if (smc_info(k2u("#KEY"), &ki)) return 0;
    in.key = k2u("#KEY"); in.keyInfo = ki; in.data8 = 5;
    if (smc_call(&in, &out)) return 0;
    UInt32 n = ((UInt8)out.bytes[0]<<24)|((UInt8)out.bytes[1]<<16)|((UInt8)out.bytes[2]<<8)|(UInt8)out.bytes[3];
    const UInt32 flt = k2u("flt ");
    for (UInt32 i = 0; i < n; i++) {
        memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
        in.data8 = 8; in.data32 = i;
        if (smc_call(&in, &out)) continue;
        UInt32 key = out.key;
        char c0 = key >> 24, c1 = (key >> 16) & 0xff, c2 = (key >> 8) & 0xff;
        if (c0 != 'T') continue;
        int isCpu = (c1 == 'p' && c2 != 'x');   // Tp** per-sensor keys (skip Tpx summaries)
        int isGpu = (c1 == 'g');
        if (!isCpu && !isGpu) continue;
        if (smc_info(key, &ki) || ki.dataType != flt) continue;
        if (isnan(smc_float(key, ki))) continue;
        if (isCpu && nCpu < MAXK) { cpuKeys[nCpu] = key; cpuInfo[nCpu++] = ki; }
        if (isGpu && nGpu < MAXK) { gpuKeys[nGpu] = key; gpuInfo[nGpu++] = ki; }
    }
    return nCpu + nGpu;
}

static void temps(UInt32 *keys, SMCKeyInfo *info, int n, double *avg, double *mx) {
    double sum = 0, m = NAN; int c = 0;
    for (int i = 0; i < n; i++) {
        double v = smc_float(keys[i], info[i]);
        if (isnan(v)) continue;
        sum += v; c++;
        if (isnan(m) || v > m) m = v;
    }
    *avg = c ? sum / c : NAN; *mx = m;
}

static uint64_t prevBusy, prevTotal;
static double cpu_usage(void) {
    natural_t ncpu; processor_info_array_t info; mach_msg_type_number_t cnt;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &info, &cnt)) return NAN;
    uint64_t busy = 0, total = 0;
    processor_cpu_load_info_t l = (processor_cpu_load_info_t)info;
    for (natural_t i = 0; i < ncpu; i++) {
        uint64_t u = l[i].cpu_ticks[CPU_STATE_USER], s = l[i].cpu_ticks[CPU_STATE_SYSTEM],
                 n = l[i].cpu_ticks[CPU_STATE_NICE], id = l[i].cpu_ticks[CPU_STATE_IDLE];
        busy += u + s + n; total += u + s + n + id;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, cnt * sizeof(integer_t));
    double r = NAN;
    if (prevTotal && total > prevTotal) r = 100.0 * (double)(busy - prevBusy) / (double)(total - prevTotal);
    prevBusy = busy; prevTotal = total;
    return r;
}

/* CPU (ECPU/PCPU) & GPU (GPUPH) residency and active frequency via IOReport + pmgr voltage-states.
 * IOAccelerator "Device Utilization %" under-reads with Metal 4 games, so it is only the fallback. */
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern void IOReportMergeChannels(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern int IOReportStateGetCount(CFDictionaryRef);
extern CFStringRef IOReportStateGetNameForIndex(CFDictionaryRef, int);
extern int64_t IOReportStateGetResidency(CFDictionaryRef, int);

#define MAX_PSTATES 64
static double eFreqsMHz[MAX_PSTATES], pFreqsMHz[MAX_PSTATES], gFreqsMHz[MAX_PSTATES];
static int nEFreqs, nPFreqs, nGFreqs, freqInitDone;

static int load_pmgr_freqs(io_registry_entry_t pmgr, CFStringRef key, double *out, int maxN, int skipZero) {
    CFDataRef data = IORegistryEntryCreateCFProperty(pmgr, key, kCFAllocatorDefault, 0);
    if (!data || CFGetTypeID(data) != CFDataGetTypeID()) { if (data) CFRelease(data); return 0; }
    const uint8_t *b = CFDataGetBytePtr(data);
    CFIndex len = CFDataGetLength(data);
    int n = 0;
    for (CFIndex off = 0; off + 8 <= len && n < maxN; off += 8) {
        uint32_t hz = 0;
        memcpy(&hz, b + off, 4);
        if (skipZero && hz == 0) continue;
        out[n++] = (double)hz / 1e6;
    }
    CFRelease(data);
    return n;
}

static void init_pmgr_freqs(void) {
    if (freqInitDone) return;
    freqInitDone = 1;
    io_service_t pmgr = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("pmgr"));
    if (!pmgr) return;
    nEFreqs = load_pmgr_freqs(pmgr, CFSTR("voltage-states1-sram"), eFreqsMHz, MAX_PSTATES, 1);
    nPFreqs = load_pmgr_freqs(pmgr, CFSTR("voltage-states5-sram"), pFreqsMHz, MAX_PSTATES, 1);
    nGFreqs = load_pmgr_freqs(pmgr, CFSTR("voltage-states9-sram"), gFreqsMHz, MAX_PSTATES, 1);
    if (!nGFreqs) nGFreqs = load_pmgr_freqs(pmgr, CFSTR("voltage-states9"), gFreqsMHz, MAX_PSTATES, 1);
    IOObjectRelease(pmgr);
}

static IOReportSubscriptionRef iorSub; static CFMutableDictionaryRef iorChan; static CFDictionaryRef iorPrev;
static void sample_ioreport(NHReadings *r) {
    r->nCores = 0;
    r->pCpuUsage = r->eCpuUsage = r->pCpuFreqMHz = r->eCpuFreqMHz = r->gpuUsage = r->gpuFreqMHz = NAN;
    init_pmgr_freqs();
    if (!iorSub) {
        CFDictionaryRef chG = IOReportCopyChannelsInGroup(CFSTR("GPU Stats"), CFSTR("GPU Performance States"), 0, 0, 0);
        CFDictionaryRef chC = IOReportCopyChannelsInGroup(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
        if (!chG && !chC) return;
        CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, chG ? chG : chC);
        if (chG && chC) IOReportMergeChannels(m, chC, NULL);
        if (chG) CFRelease(chG);
        if (chC) CFRelease(chC);
        iorSub = IOReportCreateSubscription(NULL, m, &iorChan, 0, NULL);
        CFRelease(m);
        if (!iorSub) return;
    }
    CFDictionaryRef now = IOReportCreateSamples(iorSub, iorChan, NULL);
    if (!now) return;
    if (iorPrev) {
        CFDictionaryRef d = IOReportCreateSamplesDelta(iorPrev, now, NULL);
        CFArrayRef arr = d ? CFDictionaryGetValue(d, CFSTR("IOReportChannels")) : NULL;
        double eUseSum = 0, pUseSum = 0, eFreqNum = 0, eFreqDen = 0, pFreqNum = 0, pFreqDen = 0;
        int eCnt = 0, pCnt = 0;
        for (CFIndex i = 0; arr && i < CFArrayGetCount(arr); i++) {
            CFDictionaryRef c = CFArrayGetValueAtIndex(arr, i);
            CFStringRef name = IOReportChannelGetChannelName(c);
            if (!name) continue;
            char nm[32] = "";
            if (!CFStringGetCString(name, nm, sizeof nm, kCFStringEncodingUTF8)) continue;
            int isGPU = (strcmp(nm, "GPUPH") == 0);
            int isE   = (strncmp(nm, "ECPU", 4) == 0 && nm[4] >= '0' && nm[4] <= '9');
            int isP   = (strncmp(nm, "PCPU", 4) == 0 && nm[4] >= '0' && nm[4] <= '9');
            if (!isGPU && !isE && !isP) continue;
            const double *ftab = isGPU ? gFreqsMHz : (isE ? eFreqsMHz : pFreqsMHz);
            int nF = isGPU ? nGFreqs : (isE ? nEFreqs : nPFreqs);
            int64_t tot = 0, active = 0;
            double fsum = 0;
            int aIdx = 0;
            int nStates = IOReportStateGetCount(c);
            for (int j = 0; j < nStates; j++) {
                int64_t v = IOReportStateGetResidency(c, j);
                CFStringRef sn = IOReportStateGetNameForIndex(c, j);
                int isIdle = (sn && (CFEqual(sn, CFSTR("IDLE")) || CFEqual(sn, CFSTR("OFF")) || CFEqual(sn, CFSTR("DOWN"))));
                tot += v;
                if (!isIdle) {
                    active += v;
                    if (aIdx < nF && v > 0) fsum += (double)v * ftab[aIdx];
                    aIdx++;
                }
            }
            if (tot <= 0) continue;
            double pct = 100.0 * (double)active / (double)tot;
            if (!isGPU && r->nCores < NH_MAXCORES) {
                NHCore *k = &r->cores[r->nCores++];
                k->isP = isP; k->index = isP ? pCnt : eCnt; k->usage = pct;
                k->freqMHz = (active > 0 && nF > 0) ? fsum / (double)active : NAN;
                k->tempAvg = k->tempMax = NAN; k->tempShared = 1;
            }
            if (isGPU) {
                r->gpuUsage = pct;
                if (active > 0 && nF > 0) r->gpuFreqMHz = fsum / (double)active;
            } else if (isE) {
                eUseSum += pct; eCnt++;
                eFreqNum += fsum; eFreqDen += (double)active;
            } else if (isP) {
                pUseSum += pct; pCnt++;
                pFreqNum += fsum; pFreqDen += (double)active;
            }
        }
        if (eCnt > 0) {
            r->eCpuUsage = eUseSum / (double)eCnt;
            if (eFreqDen > 0 && nEFreqs > 0) r->eCpuFreqMHz = eFreqNum / eFreqDen;
        }
        if (pCnt > 0) {
            r->pCpuUsage = pUseSum / (double)pCnt;
            if (pFreqDen > 0 && nPFreqs > 0) r->pCpuFreqMHz = pFreqNum / pFreqDen;
        }
        if (d) CFRelease(d);
        CFRelease(iorPrev);
    }
    iorPrev = now;
}

static double gpu_usage_accel(void) {
    io_iterator_t it; double r = NAN;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it)) return r;
    io_object_t o;
    while ((o = IOIteratorNext(it))) {
        CFMutableDictionaryRef props = NULL;
        if (IORegistryEntryCreateCFProperties(o, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
            CFDictionaryRef ps = CFDictionaryGetValue(props, CFSTR("PerformanceStatistics"));
            if (ps && CFGetTypeID(ps) == CFDictionaryGetTypeID()) {
                CFNumberRef v = CFDictionaryGetValue(ps, CFSTR("Device Utilization %"));
                long long x;
                if (v && CFNumberGetValue(v, kCFNumberLongLongType, &x)) r = (double)x;
            }
            CFRelease(props);
        }
        IOObjectRelease(o);
        if (!isnan(r)) break;
    }
    IOObjectRelease(it);
    return r;
}

static void memory(double *used, double *total, double *swap) {
    uint64_t memsize = 0; size_t sz = sizeof memsize;
    sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0);
    *total = memsize / 1073741824.0;
    vm_statistics64_data_t vm; mach_msg_type_number_t c = HOST_VM_INFO64_COUNT;
    vm_size_t page; host_page_size(mach_host_self(), &page);
    *used = NAN;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &c) == KERN_SUCCESS) {
        // Activity Monitor "Memory Used" = app memory (internal - purgeable) + wired + compressed
        uint64_t app = vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0;
        *used = (double)(app + vm.wire_count + vm.compressor_page_count) * page / 1073741824.0;
    }
    struct xsw_usage sw; sz = sizeof sw;
    *swap = sysctlbyname("vm.swapusage", &sw, &sz, NULL, 0) == 0 ? sw.xsu_used / 1073741824.0 : NAN;
}

/* Temperature of each core. The A18 Pro (Mac17,5) has sensor groups of three keys: lowest, average, hottest.
 * Measured 27 Dec 2026 by loading one core at a time: Tp00/Tp04 follow P0 and Tp08/Tp0C follow P1 (the
 * difference between the groups follows the difference in load, r = 0.68). The four E-cores have only two
 * groups between them, and neither follows one core, so they share one temperature. Other Macs: the CPU's. */
static double mean2(const char *a, const char *b) {
    double s = 0; int n = 0; const char *k[2] = { a, b };
    for (int i = 0; i < 2; i++) {
        SMCKeyInfo ki; UInt32 key = k2u(k[i]);
        if (smc_info(key, &ki)) continue;
        double v = smc_float(key, ki);
        if (!isnan(v)) { s += v; n++; }
    }
    return n ? s / n : NAN;
}
static double max2(const char *a, const char *b) {
    double m = NAN; const char *k[2] = { a, b };
    for (int i = 0; i < 2; i++) {
        SMCKeyInfo ki; UInt32 key = k2u(k[i]);
        if (smc_info(key, &ki)) continue;
        double v = smc_float(key, ki);
        if (!isnan(v) && (isnan(m) || v > m)) m = v;
    }
    return m;
}
static void core_temps(NHReadings *r) {
    static int neo = -1;
    if (neo < 0) { char m[32] = ""; size_t n = sizeof m - 1; sysctlbyname("hw.model", m, &n, NULL, 0); neo = !strcmp(m, "Mac17,5"); }
    double eAvg = neo ? mean2("Te05", "Te0S") : NAN, eMax = neo ? max2("Te06", "Te0T") : NAN;
    for (int i = 0; i < r->nCores; i++) {
        NHCore *k = &r->cores[i];
        k->tempShared = 1; k->tempAvg = r->cpuTempAvg; k->tempMax = r->cpuTempMax;
        if (!neo) continue;
        if (k->isP && k->index < 2) {
            k->tempAvg = k->index ? mean2("Tp09", "Tp0D") : mean2("Tp01", "Tp05");
            k->tempMax = k->index ? max2("Tp0A", "Tp0E") : max2("Tp02", "Tp06");
            k->tempShared = 0;
        } else if (!k->isP && !isnan(eAvg)) { k->tempAvg = eAvg; k->tempMax = eMax; }
    }
    NHCore t[NH_MAXCORES]; int n = 0;   /* P-cores first */
    for (int p = 1; p >= 0; p--) for (int i = 0; i < r->nCores; i++) if (r->cores[i].isP == p) t[n++] = r->cores[i];
    memcpy(r->cores, t, sizeof(NHCore) * n);
}

void nh_sample(NHReadings *r) {
    r->cpuUsage = cpu_usage();
    sample_ioreport(r);
    if (isnan(r->gpuUsage)) r->gpuUsage = gpu_usage_accel();
    temps(cpuKeys, cpuInfo, nCpu, &r->cpuTempAvg, &r->cpuTempMax);
    temps(gpuKeys, gpuInfo, nGpu, &r->gpuTempAvg, &r->gpuTempMax);
    core_temps(r);
    memory(&r->ramUsedGB, &r->ramTotalGB, &r->swapUsedGB);
}
