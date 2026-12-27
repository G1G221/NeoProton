/* SPDX-License-Identifier: GPL-3.0-or-later
 * NeoProton's dxgi.dll. DirectX 10/11 (DXMT) and DirectX 12 (vkd3d-proton) each bring their own DXGI, but a program
 * can load only one, and many games use both. This one hands everything to DXMT's (dxgi_dxmt.dll); only a swap chain
 * asked for by a DirectX 12 command queue comes from DXVK's (dxgi_vk.dll), which vkd3d-proton presents through. */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_6.h>
typedef HRESULT (WINAPI *create1_t)(REFIID, void **);
typedef HRESULT (WINAPI *create2_t)(UINT, REFIID, void **);
typedef HRESULT (STDMETHODCALLTYPE *chain_t)(IDXGIFactory *, IUnknown *, DXGI_SWAP_CHAIN_DESC *, IDXGISwapChain **);
typedef HRESULT (STDMETHODCALLTYPE *hwnd_t)(IDXGIFactory2 *, IUnknown *, HWND, const DXGI_SWAP_CHAIN_DESC1 *,
        const DXGI_SWAP_CHAIN_FULLSCREEN_DESC *, IDXGIOutput *, IDXGISwapChain1 **);
enum { SLOT_CHAIN = 10, SLOT_HWND = 15 };
static SRWLOCK lock = SRWLOCK_INIT;
static HMODULE dxmt, vk;
static chain_t real_chain;
static hwnd_t real_hwnd;

static HMODULE side(HMODULE *m, const WCHAR *name)
{
    HMODULE h = *m;
    if (!h) { h = LoadLibraryExW(name, NULL, LOAD_LIBRARY_SEARCH_SYSTEM32); InterlockedExchangePointer((void **)m, h); }
    return h;
}
/* DXVK's factory for a DirectX 12 queue, NULL for every other device */
static IDXGIFactory2 *vk_factory(IUnknown *device)
{
    ID3D12CommandQueue *q; IDXGIFactory2 *f = NULL; create1_t create;
    if (!device || FAILED(IUnknown_QueryInterface(device, &IID_ID3D12CommandQueue, (void **)&q))) return NULL;
    ID3D12CommandQueue_Release(q);
    if (side(&vk, L"dxgi_vk.dll") && (create = (create1_t)(void *)GetProcAddress(vk, "CreateDXGIFactory1")))
        create(&IID_IDXGIFactory2, (void **)&f);
    return f;
}
static HRESULT STDMETHODCALLTYPE chain(IDXGIFactory *self, IUnknown *device, DXGI_SWAP_CHAIN_DESC *desc, IDXGISwapChain **out)
{
    IDXGIFactory2 *f = vk_factory(device); HRESULT hr;
    if (!f) return real_chain(self, device, desc, out);
    hr = IDXGIFactory2_CreateSwapChain(f, device, desc, out); IDXGIFactory2_Release(f); return hr;
}
static HRESULT STDMETHODCALLTYPE chain_hwnd(IDXGIFactory2 *self, IUnknown *device, HWND w, const DXGI_SWAP_CHAIN_DESC1 *desc,
        const DXGI_SWAP_CHAIN_FULLSCREEN_DESC *full, IDXGIOutput *output, IDXGISwapChain1 **out)
{
    IDXGIFactory2 *f = vk_factory(device); HRESULT hr;
    if (!f) return real_hwnd(self, device, w, desc, full, output, out);
    /* output belongs to DXMT's DXGI, DXVK's cannot use it: it picks the window's own monitor */
    hr = IDXGIFactory2_CreateSwapChainForHwnd(f, device, w, desc, full, NULL, out); IDXGIFactory2_Release(f); return hr;
}
static void put(void **slot, void *fn)
{
    DWORD old;
    if (VirtualProtect(slot, sizeof(*slot), PAGE_READWRITE, &old)) { InterlockedExchangePointer(slot, fn); VirtualProtect(slot, sizeof(*slot), old, &old); }
}
/* DXMT has one factory class, so one table of functions: changed once */
static HRESULT hook(HRESULT hr, void **out)
{
    IDXGIFactory2 *f;
    if (FAILED(hr) || !out || !*out || FAILED(IUnknown_QueryInterface((IUnknown *)*out, &IID_IDXGIFactory2, (void **)&f))) return hr;
    void **vt = *(void ***)f;
    AcquireSRWLockExclusive(&lock);
    if (vt[SLOT_CHAIN] != (void *)chain) {
        real_chain = (chain_t)vt[SLOT_CHAIN]; real_hwnd = (hwnd_t)vt[SLOT_HWND];
        put(&vt[SLOT_HWND], (void *)chain_hwnd); put(&vt[SLOT_CHAIN], (void *)chain);
    }
    ReleaseSRWLockExclusive(&lock);
    IDXGIFactory2_Release(f); return hr;
}
static void *fn(const char *name) { HMODULE m = side(&dxmt, L"dxgi_dxmt.dll"); return m ? (void *)GetProcAddress(m, name) : NULL; }
HRESULT WINAPI neo_CreateDXGIFactory(REFIID iid, void **out)
{ create1_t f = (create1_t)fn("CreateDXGIFactory"); return f ? hook(f(iid, out), out) : DXGI_ERROR_UNSUPPORTED; }
HRESULT WINAPI neo_CreateDXGIFactory1(REFIID iid, void **out)
{ create1_t f = (create1_t)fn("CreateDXGIFactory1"); return f ? hook(f(iid, out), out) : DXGI_ERROR_UNSUPPORTED; }
HRESULT WINAPI neo_CreateDXGIFactory2(UINT flags, REFIID iid, void **out)
{ create2_t f = (create2_t)fn("CreateDXGIFactory2"); return f ? hook(f(flags, iid, out), out) : DXGI_ERROR_UNSUPPORTED; }
HRESULT WINAPI neo_DXGIDeclareAdapterRemovalSupport(void)
{ HRESULT (WINAPI *f)(void) = fn("DXGIDeclareAdapterRemovalSupport"); return f ? f() : S_OK; }
HRESULT WINAPI neo_DXGIGetDebugInterface1(UINT flags, REFIID iid, void **out)
{ create2_t f = (create2_t)fn("DXGIGetDebugInterface1"); return f ? f(flags, iid, out) : E_NOINTERFACE; }
