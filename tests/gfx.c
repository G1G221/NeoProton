/* SPDX-License-Identifier: GPL-3.0-or-later
 * One small "game" per graphics system (-DAPI=8,9,10,11,12,7 for DirectDraw,1 for OpenGL,2 for Vulkan): makes a window
 * and a device, clears to a colour and reads the pixel back. Prints "PASS ..." or "FAIL <step>". */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <stdio.h>
/* the result goes to <program>.txt: Steam's launcher has no console */
__attribute__((constructor)) static void out(void){char n[MAX_PATH+8];GetModuleFileNameA(0,n,MAX_PATH);lstrcatA(n,".txt");freopen(n,"w",stdout);setvbuf(stdout,0,_IONBF,0);puts("started");}
static HWND win(void){WNDCLASSA c={0};c.lpfnWndProc=DefWindowProcA;c.hInstance=GetModuleHandleA(0);c.lpszClassName="t";c.style=CS_OWNDC;RegisterClassA(&c);
 return CreateWindowA("t","NeoProton test",WS_POPUP|WS_VISIBLE,0,0,320,240,0,0,c.hInstance,0);}
#define T(e) do{HRESULT h_=(e);if(FAILED(h_)){printf("FAIL %s %08lx\n",#e,(long)h_);return 1;}}while(0)
#define OK(p,want) do{unsigned p_=(p);if((p_&0xffffff)!=(want)){printf("FAIL pixel %06x\n",p_&0xffffff);return 1;}printf("PASS %06x\n",p_&0xffffff);return 0;}while(0)
#if API==9
#include <d3d9.h>
int main(void){IDirect3D9*d=Direct3DCreate9(D3D_SDK_VERSION);IDirect3DDevice9*v;IDirect3DSurface9*b,*s;D3DLOCKED_RECT r;D3DADAPTER_IDENTIFIER9 a;
 D3DPRESENT_PARAMETERS p={0};if(!d){puts("FAIL Direct3DCreate9");return 1;}p.Windowed=1;p.SwapEffect=D3DSWAPEFFECT_DISCARD;p.BackBufferFormat=D3DFMT_X8R8G8B8;p.hDeviceWindow=win();p.BackBufferWidth=320;p.BackBufferHeight=240;
 T(IDirect3D9_CreateDevice(d,0,D3DDEVTYPE_HAL,p.hDeviceWindow,D3DCREATE_HARDWARE_VERTEXPROCESSING,&p,&v));
 T(IDirect3DDevice9_Clear(v,0,0,D3DCLEAR_TARGET,0xff204060,1,0));T(IDirect3DDevice9_GetBackBuffer(v,0,0,0,&b));
 T(IDirect3DDevice9_CreateOffscreenPlainSurface(v,320,240,D3DFMT_X8R8G8B8,D3DPOOL_SYSTEMMEM,&s,0));T(IDirect3DDevice9_GetRenderTargetData(v,b,s));
 T(IDirect3DSurface9_LockRect(s,&r,0,D3DLOCK_READONLY));T(IDirect3DDevice9_Present(v,0,0,0,0));T(IDirect3D9_GetAdapterIdentifier(d,0,0,&a));printf("%s: ",a.Description);OK(*(unsigned*)r.pBits,0x204060);}
#elif API==8
#include <d3d8.h>
int main(void){IDirect3D8*d=Direct3DCreate8(220);IDirect3DDevice8*v;IDirect3DSurface8*b,*s;D3DLOCKED_RECT r;D3DPRESENT_PARAMETERS p={0};if(!d){puts("FAIL Direct3DCreate8");return 1;}
 p.Windowed=1;p.SwapEffect=D3DSWAPEFFECT_DISCARD;p.BackBufferFormat=D3DFMT_X8R8G8B8;p.hDeviceWindow=win();p.BackBufferWidth=320;p.BackBufferHeight=240;
 T(IDirect3D8_CreateDevice(d,0,D3DDEVTYPE_HAL,p.hDeviceWindow,D3DCREATE_HARDWARE_VERTEXPROCESSING,&p,&v));
 T(IDirect3DDevice8_Clear(v,0,0,D3DCLEAR_TARGET,0xff204060,1,0));T(IDirect3DDevice8_GetBackBuffer(v,0,0,&b));T(IDirect3DDevice8_CreateImageSurface(v,320,240,D3DFMT_X8R8G8B8,&s));
 T(IDirect3DDevice8_CopyRects(v,b,0,0,s,0));T(IDirect3DSurface8_LockRect(s,&r,0,D3DLOCK_READONLY));T(IDirect3DDevice8_Present(v,0,0,0,0));OK(*(unsigned*)r.pBits,0x204060);}
#elif API==7
#include <ddraw.h>
int main(void){IDirectDraw7*d;IDirectDrawSurface7*s,*b;DDSURFACEDESC2 q={sizeof(q)};DDBLTFX f={sizeof(f)};HWND w=win();SetForegroundWindow(w);
 T(DirectDrawCreateEx(0,(void**)&d,&IID_IDirectDraw7,0));T(IDirectDraw7_SetCooperativeLevel(d,w,DDSCL_EXCLUSIVE|DDSCL_FULLSCREEN));T(IDirectDraw7_SetDisplayMode(d,640,480,32,0,0));
 q.dwFlags=DDSD_CAPS|DDSD_BACKBUFFERCOUNT;q.ddsCaps.dwCaps=DDSCAPS_PRIMARYSURFACE|DDSCAPS_FLIP|DDSCAPS_COMPLEX;q.dwBackBufferCount=1;T(IDirectDraw7_CreateSurface(d,&q,&s,0));
 DDSCAPS2 c={DDSCAPS_BACKBUFFER};T(IDirectDrawSurface7_GetAttachedSurface(s,&c,&b));f.dwFillColor=0x204060;T(IDirectDrawSurface7_Blt(b,0,0,0,DDBLT_COLORFILL|DDBLT_WAIT,&f));
 q.dwSize=sizeof(q);T(IDirectDrawSurface7_Lock(b,0,&q,DDLOCK_WAIT,0));unsigned p=*(unsigned*)q.lpSurface;IDirectDrawSurface7_Unlock(b,0);T(IDirectDrawSurface7_Flip(s,0,DDFLIP_WAIT));IDirectDraw7_RestoreDisplayMode(d);OK(p,0x204060);}
#elif API==10||API==11
#include <d3d10_1.h>
#include <d3d11.h>
int main(void){DXGI_SWAP_CHAIN_DESC c={0};IDXGISwapChain*s;c.BufferDesc.Width=320;c.BufferDesc.Height=240;c.BufferDesc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;c.SampleDesc.Count=1;c.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;c.BufferCount=2;c.OutputWindow=win();c.Windowed=1;
 float k[4]={0x20/255.f,0x40/255.f,0x60/255.f,1};
#if API==11
 ID3D11Device*v;ID3D11DeviceContext*x;ID3D11Texture2D*b,*t;ID3D11RenderTargetView*r;D3D11_TEXTURE2D_DESC q;D3D11_MAPPED_SUBRESOURCE m;D3D_FEATURE_LEVEL l;
 T(D3D11CreateDeviceAndSwapChain(0,D3D_DRIVER_TYPE_HARDWARE,0,0,0,0,D3D11_SDK_VERSION,&c,&s,&v,&l,&x));T(IDXGISwapChain_GetBuffer(s,0,&IID_ID3D11Texture2D,(void**)&b));T(ID3D11Device_CreateRenderTargetView(v,(void*)b,0,&r));
 ID3D11DeviceContext_ClearRenderTargetView(x,r,k);ID3D11Texture2D_GetDesc(b,&q);q.Usage=D3D11_USAGE_STAGING;q.BindFlags=0;q.MiscFlags=0;q.CPUAccessFlags=D3D11_CPU_ACCESS_READ;T(ID3D11Device_CreateTexture2D(v,&q,0,&t));
 ID3D11DeviceContext_CopyResource(x,(void*)t,(void*)b);T(ID3D11DeviceContext_Map(x,(void*)t,0,D3D11_MAP_READ,0,&m));T(IDXGISwapChain_Present(s,0,0));printf("level %x: ",l);OK(*(unsigned*)m.pData,0x204060);
#else
 ID3D10Device*v;ID3D10Texture2D*b,*t;ID3D10RenderTargetView*r;D3D10_TEXTURE2D_DESC q;D3D10_MAPPED_TEXTURE2D m;
 T(D3D10CreateDeviceAndSwapChain(0,D3D10_DRIVER_TYPE_HARDWARE,0,0,D3D10_SDK_VERSION,&c,&s,&v));T(IDXGISwapChain_GetBuffer(s,0,&IID_ID3D10Texture2D,(void**)&b));T(ID3D10Device_CreateRenderTargetView(v,(void*)b,0,&r));
 ID3D10Device_ClearRenderTargetView(v,r,k);ID3D10Texture2D_GetDesc(b,&q);q.Usage=D3D10_USAGE_STAGING;q.BindFlags=0;q.MiscFlags=0;q.CPUAccessFlags=D3D10_CPU_ACCESS_READ;T(ID3D10Device_CreateTexture2D(v,&q,0,&t));
 ID3D10Device_CopyResource(v,(void*)t,(void*)b);T(ID3D10Texture2D_Map(t,0,D3D10_MAP_READ,0,&m));T(IDXGISwapChain_Present(s,0,0));OK(*(unsigned*)m.pData,0x204060);
#endif
}
#elif API==12
#include <d3d11.h>
#include <d3d12.h>
#include <d3dcompiler.h>
#include <dxgi1_4.h>
static const char sh[]="float4 v(uint i:SV_VertexID):SV_Position{return float4(i==1?3:-1,i==2?3:-1,0,1);} cbuffer c:register(b0){float4 k;} float4 p():SV_Target{return k;}";
int main(void){ID3D12Device*v;ID3D12CommandQueue*q;D3D12_COMMAND_QUEUE_DESC d={0};IDXGIFactory4*f;IDXGISwapChain1*s;DXGI_SWAP_CHAIN_DESC1 c={0};int best=0,l[]={0xb000,0xb100,0xc000,0xc100,0xc200};
 for(int i=0;i<5;i++)if(SUCCEEDED(D3D12CreateDevice(0,l[i],&IID_ID3D12Device,0)))best=l[i];
 IDXGIAdapter*ad;T(CreateDXGIFactory1(&IID_IDXGIFactory4,(void**)&f));T(IDXGIFactory4_EnumAdapters(f,0,&ad));
#ifdef BOTH   /* a game that uses DirectX 11 and 12 in one program */
 {ID3D11Device*e;ID3D11DeviceContext*x;DXGI_SWAP_CHAIN_DESC g={0};IDXGISwapChain*w;g.BufferDesc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;g.SampleDesc.Count=1;g.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;g.BufferCount=2;g.OutputWindow=win();g.Windowed=1;
 T(D3D11CreateDevice(ad,D3D_DRIVER_TYPE_UNKNOWN,0,0,0,0,D3D11_SDK_VERSION,&e,0,&x));T(IDXGIFactory4_CreateSwapChain(f,(IUnknown*)e,&g,&w));T(IDXGISwapChain_Present(w,0,0));printf("DX11 ok, ");}
#endif
 T(D3D12CreateDevice((IUnknown*)ad,D3D_FEATURE_LEVEL_11_0,&IID_ID3D12Device,(void**)&v));T(ID3D12Device_CreateCommandQueue(v,&d,&IID_ID3D12CommandQueue,(void**)&q));
 c.Width=320;c.Height=240;c.Format=DXGI_FORMAT_R8G8B8A8_UNORM;c.SampleDesc.Count=1;c.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;c.BufferCount=2;c.SwapEffect=DXGI_SWAP_EFFECT_FLIP_DISCARD;
 T(IDXGIFactory4_CreateSwapChainForHwnd(f,(IUnknown*)q,win(),&c,0,0,&s));
 /* draw a full-screen triangle with a shader into the back buffer, copy it out and look at it */
 ID3D12Resource*b,*o;T(IDXGISwapChain1_GetBuffer(s,0,&IID_ID3D12Resource,(void**)&b));
 ID3DBlob*vs,*ps,*rs;T(D3DCompile(sh,sizeof(sh)-1,0,0,0,"v","vs_5_0",0,0,&vs,0));T(D3DCompile(sh,sizeof(sh)-1,0,0,0,"p","ps_5_0",0,0,&ps,0));
 D3D12_ROOT_PARAMETER rp={D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS};rp.Constants.Num32BitValues=4;D3D12_ROOT_SIGNATURE_DESC rd={1,&rp,0,0,0};ID3D12RootSignature*r;
 T(D3D12SerializeRootSignature(&rd,D3D_ROOT_SIGNATURE_VERSION_1,&rs,0));T(ID3D12Device_CreateRootSignature(v,0,ID3D10Blob_GetBufferPointer(rs),ID3D10Blob_GetBufferSize(rs),&IID_ID3D12RootSignature,(void**)&r));
 D3D12_GRAPHICS_PIPELINE_STATE_DESC g={0};ID3D12PipelineState*z;g.pRootSignature=r;g.VS.pShaderBytecode=ID3D10Blob_GetBufferPointer(vs);g.VS.BytecodeLength=ID3D10Blob_GetBufferSize(vs);g.PS.pShaderBytecode=ID3D10Blob_GetBufferPointer(ps);g.PS.BytecodeLength=ID3D10Blob_GetBufferSize(ps);
 g.BlendState.RenderTarget[0].RenderTargetWriteMask=15;g.SampleMask=~0u;g.RasterizerState.FillMode=D3D12_FILL_MODE_SOLID;g.RasterizerState.CullMode=D3D12_CULL_MODE_NONE;g.PrimitiveTopologyType=D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;g.NumRenderTargets=1;g.RTVFormats[0]=c.Format;g.SampleDesc.Count=1;
 T(ID3D12Device_CreateGraphicsPipelineState(v,&g,&IID_ID3D12PipelineState,(void**)&z));
 D3D12_DESCRIPTOR_HEAP_DESC hd={D3D12_DESCRIPTOR_HEAP_TYPE_RTV,1};ID3D12DescriptorHeap*h;T(ID3D12Device_CreateDescriptorHeap(v,&hd,&IID_ID3D12DescriptorHeap,(void**)&h));D3D12_CPU_DESCRIPTOR_HANDLE t;
 ((D3D12_CPU_DESCRIPTOR_HANDLE*(STDMETHODCALLTYPE*)(void*,void*))h->lpVtbl->GetCPUDescriptorHandleForHeapStart)(h,&t);ID3D12Device_CreateRenderTargetView(v,b,0,t);
 ID3D12CommandAllocator*a;ID3D12GraphicsCommandList*x;T(ID3D12Device_CreateCommandAllocator(v,0,&IID_ID3D12CommandAllocator,(void**)&a));T(ID3D12Device_CreateCommandList(v,0,0,a,z,&IID_ID3D12GraphicsCommandList,(void**)&x));
 D3D12_HEAP_PROPERTIES hp={D3D12_HEAP_TYPE_READBACK};D3D12_RESOURCE_DESC od={D3D12_RESOURCE_DIMENSION_BUFFER,0,1280*240,1,1,1,0,{1,0},D3D12_TEXTURE_LAYOUT_ROW_MAJOR,0};
 T(ID3D12Device_CreateCommittedResource(v,&hp,0,&od,D3D12_RESOURCE_STATE_COPY_DEST,0,&IID_ID3D12Resource,(void**)&o));
 D3D12_RESOURCE_BARRIER y={0};y.Transition.pResource=b;y.Transition.StateBefore=0;y.Transition.StateAfter=D3D12_RESOURCE_STATE_RENDER_TARGET;ID3D12GraphicsCommandList_ResourceBarrier(x,1,&y);
 D3D12_VIEWPORT vp={0,0,320,240,0,1};D3D12_RECT sc={0,0,320,240};float k[4]={0x20/255.f,0x40/255.f,0x60/255.f,1};
 ID3D12GraphicsCommandList_SetGraphicsRootSignature(x,r);ID3D12GraphicsCommandList_SetGraphicsRoot32BitConstants(x,0,4,k,0);ID3D12GraphicsCommandList_RSSetViewports(x,1,&vp);ID3D12GraphicsCommandList_RSSetScissorRects(x,1,&sc);
 ID3D12GraphicsCommandList_OMSetRenderTargets(x,1,&t,0,0);ID3D12GraphicsCommandList_IASetPrimitiveTopology(x,D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);ID3D12GraphicsCommandList_DrawInstanced(x,3,1,0,0);
 y.Transition.StateBefore=D3D12_RESOURCE_STATE_RENDER_TARGET;y.Transition.StateAfter=D3D12_RESOURCE_STATE_COPY_SOURCE;ID3D12GraphicsCommandList_ResourceBarrier(x,1,&y);
 D3D12_TEXTURE_COPY_LOCATION from={b,D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX},to={o,D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT};to.PlacedFootprint.Footprint.Format=c.Format;to.PlacedFootprint.Footprint.Width=320;to.PlacedFootprint.Footprint.Height=240;to.PlacedFootprint.Footprint.Depth=1;to.PlacedFootprint.Footprint.RowPitch=1280;
 ID3D12GraphicsCommandList_CopyTextureRegion(x,&to,0,0,0,&from,0);y.Transition.StateBefore=D3D12_RESOURCE_STATE_COPY_SOURCE;y.Transition.StateAfter=0;ID3D12GraphicsCommandList_ResourceBarrier(x,1,&y);
 T(ID3D12GraphicsCommandList_Close(x));ID3D12CommandQueue_ExecuteCommandLists(q,1,(ID3D12CommandList**)&x);T(IDXGISwapChain1_Present(s,0,0));
 ID3D12Fence*e;T(ID3D12Device_CreateFence(v,0,0,&IID_ID3D12Fence,(void**)&e));T(ID3D12CommandQueue_Signal(q,e,1));for(int i=0;i<500&&ID3D12Fence_GetCompletedValue(e)<1;i++)Sleep(10);
 unsigned*m;T(ID3D12Resource_Map(o,0,0,(void**)&m));printf("level %x: ",best);OK(m[320*120+160],0x604020);}
#elif API==1
#include <GL/gl.h>
int main(void){HDC h=GetDC(win());PIXELFORMATDESCRIPTOR p={sizeof(p),1,PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL|PFD_DOUBLEBUFFER,0,32};SetPixelFormat(h,ChoosePixelFormat(h,&p),&p);HGLRC g=wglCreateContext(h);unsigned x=0;
 if(!g||!wglMakeCurrent(h,g)){puts("FAIL wglCreateContext");return 1;}glClearColor(0x20/255.f,0x40/255.f,0x60/255.f,1);glClear(GL_COLOR_BUFFER_BIT);glReadPixels(1,1,1,1,GL_RGBA,GL_UNSIGNED_BYTE,&x);SwapBuffers(h);printf("%s: ",glGetString(GL_VERSION));OK(x,0x604020);}
#elif API==2
typedef void*(WINAPI*gp)(void*,const char*);
int main(void){HMODULE m=LoadLibraryA("vulkan-1.dll");gp g;struct{int t;const void*n;int f;const void*a;unsigned lc;const void*l;unsigned ec;const void*e;}c={1};void*i=0,*d[4];unsigned n=4;unsigned char p[2048];
 if(!m||!(g=(gp)GetProcAddress(m,"vkGetInstanceProcAddr"))){puts("FAIL vulkan-1.dll");return 1;}int r=((int(WINAPI*)(void*,void*,void**))g(0,"vkCreateInstance"))(&c,0,&i);if(r){printf("FAIL vkCreateInstance %d\n",r);return 1;}
 r=((int(WINAPI*)(void*,unsigned*,void**))g(i,"vkEnumeratePhysicalDevices"))(i,&n,d);if(r||!n){printf("FAIL no Vulkan device %d\n",r);return 1;}((void(WINAPI*)(void*,void*))g(i,"vkGetPhysicalDeviceProperties"))(d[0],p);
 printf("PASS %s, Vulkan 1.%u\n",(char*)p+20,(*(unsigned*)p>>12)&0x3ff);return 0;}
#endif
