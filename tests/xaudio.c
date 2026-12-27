/* SPDX-License-Identifier: GPL-3.0-or-later
 * Opens a sound output through XAudio2 2.7 the way games do. Exit 0: the output exists and can be used. */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <stdio.h>
DEFINE_GUID(CLSID_XA27, 0x5a508685, 0xa254, 0x4fba, 0x9b, 0x82, 0x9a, 0x24, 0xb0, 0x03, 0x06, 0xaf);
DEFINE_GUID(IID_XA27, 0x8bcf1f58, 0x9fe7, 0x4583, 0x8a, 0xc6, 0xe2, 0xad, 0xc4, 0x65, 0xc8, 0xbb);
typedef HRESULT (WINAPI *init_t)(void *, UINT32, UINT32);
typedef HRESULT (WINAPI *master_t)(void *, void **, UINT32, UINT32, UINT32, UINT32, const void *);
int main(void)
{
    static const UINT32 channels[] = {0, 2, 6};
    for (int i = 0; i < 3; i++) {
        void *xa = NULL, *voice = NULL; HRESULT hr;
        CoInitialize(NULL);
        hr = CoCreateInstance(&CLSID_XA27, NULL, CLSCTX_INPROC_SERVER, &IID_XA27, &xa);
        if (FAILED(hr)) { printf("no XAudio2 %08lx\n", (long)hr); return 1; }
        void **vt = *(void ***)xa;      /* 0-2 IUnknown, 5 Initialize, 10 CreateMasteringVoice */
        hr = ((init_t)vt[5])(xa, 0, 0xffffffff);
        if (SUCCEEDED(hr)) hr = ((master_t)vt[10])(xa, &voice, channels[i], 48000, 0, 0, NULL);
        printf("channels %u: %08lx voice %s\n", channels[i], (long)hr, voice ? "ok" : "MISSING");
        if (FAILED(hr) || !voice) return 1;
        ((ULONG (WINAPI *)(void *))vt[2])(xa);
    }
    return 0;
}
