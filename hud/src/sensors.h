// NeoHUD: hardware readings (C side). All functions are cheap and safe to call once per second.
#pragma once
#include <stdint.h>

#define NH_MAXCORES 32
typedef struct {
    int    isP;           // 1 = Performance core, 0 = Efficiency core
    int    index;         // number within its kind: P0, P1, E0 ...
    double usage;         // 0..100, active residency of this core
    double freqMHz;       // average clock while it was active
    double tempAvg, tempMax;   // degrees C, NaN if unknown
    int    tempShared;    // 1 = no sensor of its own: the temperature of its core group
} NHCore;

typedef struct {
    double cpuUsage;      // 0..100, whole Mac
    double pCpuUsage;     // 0..100, Performance cores (IOReport PCPU)
    double eCpuUsage;     // 0..100, Efficiency cores (IOReport ECPU)
    double pCpuFreqMHz;   // MHz, active weighted frequency of P-cores
    double eCpuFreqMHz;   // MHz, active weighted frequency of E-cores
    double gpuUsage;      // 0..100, IOReport GPUPH / IOAccelerator
    double gpuFreqMHz;    // MHz, active weighted frequency of GPU
    double cpuTempAvg, cpuTempMax;   // degrees C, NaN if unknown
    double gpuTempAvg, gpuTempMax;
    double ramUsedGB, ramTotalGB;
    double swapUsedGB;
    int    nCores;        // P-cores first, then E-cores
    NHCore cores[NH_MAXCORES];
} NHReadings;

int  nh_init(void);              // returns number of temperature sensors found
void nh_sample(NHReadings *out);
static inline NHCore nh_core(const NHReadings *r, int i) { return r->cores[i]; }   // Swift sees C arrays as tuples
