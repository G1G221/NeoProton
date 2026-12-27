// Draws a set of small D3D11 scenes off screen, reads each one back and prints a hash: two DXMT builds that agree draw the same picture.
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
static FILE*F; static HWND w; static ID3D11Device*d; static ID3D11DeviceContext*x; static IDXGISwapChain*sc;
static pD3DCompile comp; static char dir[300];
#define P(...) (fprintf(F,__VA_ARGS__),fflush(F))
static LONG WINAPI crash(EXCEPTION_POINTERS*e){P("CRASH %08lx\n",e->ExceptionRecord->ExceptionCode);ExitProcess(3);}
static double now(){LARGE_INTEGER a,b;QueryPerformanceCounter(&a);QueryPerformanceFrequency(&b);return a.QuadPart/(double)b.QuadPart;}
static void pump(){MSG m;while(PeekMessageA(&m,0,0,0,1)){TranslateMessage(&m);DispatchMessageA(&m);}}
static const char*S=R"(
cbuffer C:register(b0){float4 col;float4 rect;float4 misc;}
Texture2D T:register(t0);SamplerState Sm:register(s0);
struct V{float4 p:SV_Position;float2 t:TEXCOORD0;float4 c:COLOR0;};
V vs(uint i:SV_VertexID,uint n:SV_InstanceID){V o;float2 q=float2(i&1,i>>1);o.t=q;o.p=float4(rect.xy+q*rect.zw+n*misc.xy,misc.z,1);o.c=col;return o;}
float4 ps(V i):SV_Target{return i.c*T.Sample(Sm,i.t);}
float4 psc(V i):SV_Target{return i.c+float4(i.t*0.25,0,0);}
float4 pslod(V i):SV_Target{return T.SampleLevel(Sm,i.t,misc.w);}
RWTexture2D<float4> U:register(u0);RWStructuredBuffer<uint> B:register(u1);
[numthreads(8,8,1)]void cs(uint3 i:SV_DispatchThreadID){U[i.xy]=float4(i.x/128.0,i.y/128.0,(B[(i.x+i.y*128)%64]&255)/255.0,1);}
[numthreads(64,1,1)]void csinc(uint3 i:SV_DispatchThreadID){B[i.x]=B[(i.x+1)%64]*3+i.x;}
[numthreads(64,1,1)]void csadd(uint3 i:SV_DispatchThreadID){B[i.x]=B[i.x]*3+i.x;}
RWByteAddressBuffer A:register(u2);
[numthreads(1,1,1)]void csargs(){A.Store4(0,uint4(4,3,0,0));A.Store3(16,uint3(1,1,1));}
struct G{float4 p:SV_Position;float2 t:TEXCOORD0;float4 c:COLOR0;};
[maxvertexcount(6)]void gs(triangle V v[3],inout TriangleStream<G> s,uint id:SV_PrimitiveID){for(int k=0;k<2;k++){for(int j=0;j<3;j++){G g;g.p=v[j].p*float4(0.5,0.5,1,1)+float4(k-0.5,0.2*id,0,0);g.t=v[j].t;g.c=v[j].c*(k?1:0.5);s.Append(g);}s.RestartStrip();}}
struct H{float2 p:POSITION;};struct HC{float e[3]:SV_TessFactor;float i:SV_InsideTessFactor;};
H vst(uint i:SV_VertexID){H o;o.p=float2(i==1?0.9:i==2?-0.9:0,i==0?0.9:-0.9);return o;}
HC hc(InputPatch<H,3> p){HC o;o.e[0]=o.e[1]=o.e[2]=5;o.i=4;return o;}
[domain("tri")][partitioning("integer")][outputtopology("triangle_cw")][outputcontrolpoints(3)][patchconstantfunc("hc")]H hs(InputPatch<H,3> p,uint i:SV_OutputControlPointID){return p[i];}
[domain("tri")]V ds(HC h,float3 b:SV_DomainLocation,const OutputPatch<H,3> p){V o;float2 q=p[0].p*b.x+p[1].p*b.y+p[2].p*b.z;o.p=float4(q*(1-0.3*b.x*b.y),0,1);o.t=b.xy;o.c=float4(b,1);return o;}
struct IV{float3 p:POSITION;float4 c:COLOR;};V vsi(IV i){V o;o.p=float4(i.p,1);o.t=0;o.c=i.c;return o;}
)";
static ID3DBlob*C(const char*e,const char*t){ID3DBlob*b=0,*er=0;HRESULT h=comp(S,strlen(S),0,0,0,e,t,0,0,&b,&er);if(h)P("compile %s: %08lx %s\n",e,h,er?(char*)er->GetBufferPointer():"");return b;}
static ID3D11VertexShader*VS(const char*e){ID3D11VertexShader*s=0;ID3DBlob*b=C(e,"vs_5_0");if(b)d->CreateVertexShader(b->GetBufferPointer(),b->GetBufferSize(),0,&s);return s;}
static ID3D11PixelShader*PS(const char*e){ID3D11PixelShader*s=0;ID3DBlob*b=C(e,"ps_5_0");if(b)d->CreatePixelShader(b->GetBufferPointer(),b->GetBufferSize(),0,&s);return s;}
static ID3D11ComputeShader*CS(const char*e){ID3D11ComputeShader*s=0;ID3DBlob*b=C(e,"cs_5_0");if(b)d->CreateComputeShader(b->GetBufferPointer(),b->GetBufferSize(),0,&s);return s;}
struct Tex{ID3D11Texture2D*t=0;ID3D11RenderTargetView*r=0;ID3D11ShaderResourceView*s=0;ID3D11UnorderedAccessView*u=0;};
static Tex mk(int W,int bind,int mips=1,int samples=1,DXGI_FORMAT f=DXGI_FORMAT_R8G8B8A8_UNORM,const void*init=0){Tex o;D3D11_TEXTURE2D_DESC q={(UINT)W,(UINT)W,(UINT)mips,1,f,{(UINT)samples,0},D3D11_USAGE_DEFAULT,(UINT)bind,0,(UINT)(mips!=1?D3D11_RESOURCE_MISC_GENERATE_MIPS:0)};D3D11_SUBRESOURCE_DATA sd={init,(UINT)W*4,0};
 HRESULT h=d->CreateTexture2D(&q,init?&sd:0,&o.t);if(h)P("texture %08lx\n",h);if(bind&D3D11_BIND_RENDER_TARGET)d->CreateRenderTargetView(o.t,0,&o.r);if(bind&D3D11_BIND_SHADER_RESOURCE)d->CreateShaderResourceView(o.t,0,&o.s);if(bind&D3D11_BIND_UNORDERED_ACCESS)d->CreateUnorderedAccessView(o.t,0,&o.u);return o;}
static ID3D11Buffer*buf(UINT n,UINT bind,D3D11_USAGE u,UINT cpu,UINT misc=0,UINT stride=0,const void*init=0){D3D11_BUFFER_DESC q={n,u,bind,cpu,misc,stride};D3D11_SUBRESOURCE_DATA sd={init};ID3D11Buffer*b=0;HRESULT h=d->CreateBuffer(&q,init?&sd:0,&b);if(h)P("buffer %08lx\n",h);return b;}
static void shot(const char*name,ID3D11Texture2D*t,int W){D3D11_TEXTURE2D_DESC q={(UINT)W,(UINT)W,1,1,DXGI_FORMAT_R8G8B8A8_UNORM,{1,0},D3D11_USAGE_STAGING,0,D3D11_CPU_ACCESS_READ,0};ID3D11Texture2D*st;d->CreateTexture2D(&q,0,&st);x->CopySubresourceRegion(st,0,0,0,0,t,0,0);D3D11_MAPPED_SUBRESOURCE m;HRESULT h=x->Map(st,0,D3D11_MAP_READ,0,&m);if(h){P("%s: map %08lx\n",name,h);return;}
 unsigned long long H=1469598103934665603ull;unsigned long long sum=0;char p[400];sprintf(p,"%s\\%s.raw",dir,name);FILE*o=fopen(p,"wb");for(int y=0;y<W;y++){unsigned char*r=(unsigned char*)m.pData+y*m.RowPitch;if(o)fwrite(r,4,W,o);for(int i=0;i<W*4;i++){H=(H^r[i])*1099511628211ull;sum+=r[i];}}if(o)fclose(o);x->Unmap(st,0);st->Release();P("%-10s %016llx mean %.1f\n",name,H,sum/(double)(W*W*4));}
int main(int c,char**v){F=fopen(v[c-1],"w");strcpy(dir,v[c-1]);*strrchr(dir,v[c-1][strlen(v[c-1])-1]=='t'&&strrchr(dir,'\\')?'\\':'/')=0;SetUnhandledExceptionFilter(crash);
 WNDCLASSA wc={0,DefWindowProcA,0,0,GetModuleHandleA(0),0,0,0,0,"pictest"};RegisterClassA(&wc);w=CreateWindowA("pictest","pictest",WS_OVERLAPPEDWINDOW|WS_VISIBLE,50,50,656,519,0,0,0,0);
 comp=(pD3DCompile)GetProcAddress(LoadLibraryA("d3dcompiler_47.dll"),"D3DCompile");
 DXGI_SWAP_CHAIN_DESC s={{640,480,{0,0},DXGI_FORMAT_R8G8B8A8_UNORM},{1,0},DXGI_USAGE_RENDER_TARGET_OUTPUT,2,w,1,DXGI_SWAP_EFFECT_DISCARD};D3D_FEATURE_LEVEL fl;
 PFN_D3D11_CREATE_DEVICE_AND_SWAP_CHAIN cr=(PFN_D3D11_CREATE_DEVICE_AND_SWAP_CHAIN)GetProcAddress(LoadLibraryA("d3d11.dll"),"D3D11CreateDeviceAndSwapChain");
 HRESULT h=cr(0,D3D_DRIVER_TYPE_HARDWARE,0,0,0,0,D3D11_SDK_VERSION,&s,&sc,&d,&fl,&x);P("pictest %d-bit device %08lx fl %x\n",(int)sizeof(void*)*8,h,fl);if(h)return 1;
 const int RT=D3D11_BIND_RENDER_TARGET,SR=D3D11_BIND_SHADER_RESOURCE,UA=D3D11_BIND_UNORDERED_ACCESS;
 ID3D11VertexShader*vs=VS("vs"),*vst=VS("vst");ID3D11PixelShader*ps=PS("ps"),*psc=PS("psc"),*psl=PS("pslod");ID3D11ComputeShader*cs=CS("cs"),*ci=CS("csinc"),*cadd=CS("csadd"),*ca=CS("csargs");
 unsigned chk[64*64];for(int i=0;i<64*64;i++)chk[i]=0xff000000|((i%64)*4)|(((i/64)*4)<<8)|((((i%64)/8+(i/64)/8)&1)*200<<16);
 Tex tx=mk(64,SR,1,1,DXGI_FORMAT_R8G8B8A8_UNORM,chk);ID3D11SamplerState*sm;D3D11_SAMPLER_DESC sd={D3D11_FILTER_MIN_MAG_MIP_LINEAR,D3D11_TEXTURE_ADDRESS_WRAP,D3D11_TEXTURE_ADDRESS_WRAP,D3D11_TEXTURE_ADDRESS_WRAP,0,1,D3D11_COMPARISON_NEVER,{0},0,100};d->CreateSamplerState(&sd,&sm);
 ID3D11Buffer*cb=buf(48,D3D11_BIND_CONSTANT_BUFFER,D3D11_USAGE_DYNAMIC,D3D11_CPU_ACCESS_WRITE);
 D3D11_BLEND_DESC bd={};bd.RenderTarget[0]={1,D3D11_BLEND_SRC_ALPHA,D3D11_BLEND_INV_SRC_ALPHA,D3D11_BLEND_OP_ADD,D3D11_BLEND_ONE,D3D11_BLEND_ZERO,D3D11_BLEND_OP_ADD,15};ID3D11BlendState*bl;d->CreateBlendState(&bd,&bl);
 D3D11_RASTERIZER_DESC rd={D3D11_FILL_SOLID,D3D11_CULL_NONE};rd.DepthClipEnable=1;ID3D11RasterizerState*rs;d->CreateRasterizerState(&rd,&rs);
 auto state=[&](Tex&t,int W,ID3D11DepthStencilView*z=0){D3D11_VIEWPORT vp={0,0,(float)W,(float)W,0,1};x->ClearState();x->RSSetViewports(1,&vp);x->RSSetState(rs);x->OMSetRenderTargets(1,&t.r,z);x->VSSetShader(vs,0,0);x->PSSetShader(ps,0,0);x->VSSetConstantBuffers(0,1,&cb);x->PSSetConstantBuffers(0,1,&cb);x->PSSetShaderResources(0,1,&tx.s);x->PSSetSamplers(0,1,&sm);x->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);};
 auto set=[&](float r,float g,float b,float a,float X,float Y,float W,float H,float ix=0,float iy=0,float z=0,float l=0){D3D11_MAPPED_SUBRESOURCE m;x->Map(cb,0,D3D11_MAP_WRITE_DISCARD,0,&m);float q[]={r,g,b,a,X,Y,W,H,ix,iy,z,l};memcpy(m.pData,q,48);x->Unmap(cb,0);};
 float grey[]={.1f,.2f,.3f,1},black[]={0,0,0,0};
 const int W=256;Tex a=mk(W,RT|SR),b=mk(W,RT|SR),e=mk(W,RT|SR);
 auto scene=[&](Tex&t){x->ClearRenderTargetView(t.r,grey);state(t,W);x->OMSetBlendState(bl,0,~0u);for(int i=0;i<60;i++){set((i%7)/7.f+.2f,(i%5)/5.f+.1f,(i%3)/3.f+.3f,.6f,-1+i*.03f,-1+(i%10)*.17f,.4f,.3f,.05f,.02f);x->DrawInstanced(4,2,0,0);}};
 scene(a);shot("quads",a.t,W);
 // depth
 {D3D11_TEXTURE2D_DESC q={W,W,1,1,DXGI_FORMAT_D24_UNORM_S8_UINT,{1,0},D3D11_USAGE_DEFAULT,D3D11_BIND_DEPTH_STENCIL};ID3D11Texture2D*zt;ID3D11DepthStencilView*z;d->CreateTexture2D(&q,0,&zt);d->CreateDepthStencilView(zt,0,&z);D3D11_DEPTH_STENCIL_DESC dd={1,D3D11_DEPTH_WRITE_MASK_ALL,D3D11_COMPARISON_LESS,1,255,255,{D3D11_STENCIL_OP_KEEP,D3D11_STENCIL_OP_KEEP,D3D11_STENCIL_OP_INCR,D3D11_COMPARISON_ALWAYS},{D3D11_STENCIL_OP_KEEP,D3D11_STENCIL_OP_KEEP,D3D11_STENCIL_OP_INCR,D3D11_COMPARISON_ALWAYS}};ID3D11DepthStencilState*ds;d->CreateDepthStencilState(&dd,&ds);
 x->ClearRenderTargetView(a.r,grey);x->ClearDepthStencilView(z,3,1,0);state(a,W,z);x->OMSetDepthStencilState(ds,0);x->PSSetShader(psc,0,0);ID3D11Query*oq;D3D11_QUERY_DESC qd={D3D11_QUERY_OCCLUSION};d->CreateQuery(&qd,&oq);x->Begin(oq);for(int i=0;i<30;i++){set((i%7)/7.f,(i%5)/5.f,(i%3)/3.f,1,-.9f+(i%6)*.2f,-.9f+(i/6)*.3f,.7f,.7f,0,0,((i*37)%30)/30.f);x->Draw(4,0);}x->End(oq);UINT64 n=0;while(x->GetData(oq,&n,8,0)==S_FALSE)Sleep(0);
 dd.DepthEnable=0;dd.FrontFace.StencilFunc=dd.BackFace.StencilFunc=D3D11_COMPARISON_LESS;ID3D11DepthStencilState*d2;d->CreateDepthStencilState(&dd,&d2);x->OMSetDepthStencilState(d2,2);set(0,1,0,1,-1,-1,2,2);x->Draw(4,0);shot("depth",a.t,W);P("occlusion %llu\n",n);}
 // compute
 {D3D11_SUBRESOURCE_DATA z;unsigned init[64]={1,2,3};ID3D11Buffer*sb=buf(256,SR|UA,D3D11_USAGE_DEFAULT,0,D3D11_RESOURCE_MISC_BUFFER_STRUCTURED,4,init);ID3D11UnorderedAccessView*su;d->CreateUnorderedAccessView(sb,0,&su);Tex ut=mk(128,SR|UA);x->ClearState();ID3D11UnorderedAccessView*us[]={ut.u,su};x->CSSetUnorderedAccessViews(0,2,us,0);x->CSSetShader(cadd,0,0);for(int i=0;i<25;i++)x->Dispatch(1,1,1);x->CSSetShader(cs,0,0);x->Dispatch(16,16,1);x->CSSetShader(cadd,0,0);x->Dispatch(1,1,1);shot("compute",ut.t,128);
 state(a,W);x->ClearRenderTargetView(a.r,grey);x->PSSetShaderResources(0,1,&ut.s);set(1,1,1,1,-.8f,-.8f,1.6f,1.6f);x->Draw(4,0);shot("csdraw",a.t,W);
 ID3D11Buffer*st=buf(256,0,D3D11_USAGE_STAGING,D3D11_CPU_ACCESS_READ);x->CopyResource(st,sb);D3D11_MAPPED_SUBRESOURCE m;x->Map(st,0,D3D11_MAP_READ,0,&m);unsigned H=0;for(int i=0;i<64;i++)H=H*31+((unsigned*)m.pData)[i];x->Unmap(st,0);P("buffer     %08x\n",H);
 ID3D11Buffer*ab=buf(64,UA,D3D11_USAGE_DEFAULT,0,D3D11_RESOURCE_MISC_DRAWINDIRECT_ARGS|D3D11_RESOURCE_MISC_BUFFER_ALLOW_RAW_VIEWS);D3D11_UNORDERED_ACCESS_VIEW_DESC ud={DXGI_FORMAT_R32_TYPELESS,D3D11_UAV_DIMENSION_BUFFER};ud.Buffer={0,16,D3D11_BUFFER_UAV_FLAG_RAW};ID3D11UnorderedAccessView*au;h=d->CreateUnorderedAccessView(ab,&ud,&au);if(h)P("args uav %08lx\n",h);x->ClearState();x->CSSetUnorderedAccessViews(2,1,&au,0);x->CSSetShader(ca,0,0);x->Dispatch(1,1,1);state(a,W);x->ClearRenderTargetView(a.r,grey);set(1,.5f,1,1,-.9f,-.9f,.5f,.5f,.4f,.3f);x->DrawInstancedIndirect(ab,0);shot("indirect",a.t,W);}
 // mips, copies, resolve, chain
 {Tex m=mk(W,RT|SR,0);state(m,W);x->ClearRenderTargetView(m.r,grey);for(int i=0;i<40;i++){set((i%7)/7.f+.2f,(i%5)/5.f,(i%3)/3.f,1,-1+i*.04f,-1+(i%10)*.17f,.3f,.2f);x->Draw(4,0);}x->GenerateMips(m.s);state(a,W);x->PSSetShader(psl,0,0);x->PSSetShaderResources(0,1,&m.s);for(int i=0;i<4;i++){set(1,1,1,1,-1+(i&1),-1+(i>>1),1,1,0,0,0,i*1.5f);x->Draw(4,0);}shot("mips",a.t,W);}
 {scene(a);x->ClearRenderTargetView(b.r,black);for(int i=0;i<30;i++){D3D11_BOX bx={(UINT)(i*8),(UINT)((i*13)%200),0,(UINT)(i*8+20),(UINT)((i*13)%200+40),1};x->CopySubresourceRegion(b.t,0,(i*29)%220,(i*17)%200,0,a.t,0,&bx);x->CopyResource(e.t,b.t);D3D11_BOX b2={0,0,0,128,128,1};x->CopySubresourceRegion(a.t,0,64,(i%3)*32,0,e.t,0,&b2);D3D11_BOX b3={0,0,0,64,64,1};x->UpdateSubresource(a.t,0,&b3,chk,256,0);}shot("copies",b.t,W);}
 {Tex ms=mk(W,RT,1,4);state(ms,W);x->ClearRenderTargetView(ms.r,grey);x->PSSetShader(psc,0,0);for(int i=0;i<12;i++){set((i%7)/7.f,(i%5)/5.f,.5f,1,-.95f+i*.1f,-.9f+i*.07f,.33f,.41f);x->Draw(3,0);}x->ResolveSubresource(a.t,0,ms.t,0,DXGI_FORMAT_R8G8B8A8_UNORM);shot("msaa",a.t,W);}
 {scene(a);for(int i=0;i<40;i++){Tex&to=i&1?a:b,&fr=i&1?b:a;state(to,W);x->PSSetShaderResources(0,1,&fr.s);set(.99f,.98f,1,1,-1.01f,-1,2.02f,2);x->Draw(4,0);}shot("chain",a.t,W);}
 // geometry shader, tessellation, vertex buffers
 {ID3D11GeometryShader*g=0;ID3DBlob*gb=C("gs","gs_5_0");if(gb)d->CreateGeometryShader(gb->GetBufferPointer(),gb->GetBufferSize(),0,&g);state(a,W);x->ClearRenderTargetView(a.r,grey);x->PSSetShader(psc,0,0);x->GSSetShader(g,0,0);for(int i=0;i<5;i++){set(i*.2f,1-i*.2f,.5f,1,-.8f+i*.1f,-.8f,.6f,.6f,.1f,.1f);x->DrawInstanced(4,2,0,0);}shot("geometry",a.t,W);}
 {ID3D11HullShader*hs=0;ID3D11DomainShader*ds=0;ID3DBlob*hb=C("hs","hs_5_0"),*db=C("ds","ds_5_0");if(hb&&db){d->CreateHullShader(hb->GetBufferPointer(),hb->GetBufferSize(),0,&hs);d->CreateDomainShader(db->GetBufferPointer(),db->GetBufferSize(),0,&ds);state(a,W);x->ClearRenderTargetView(a.r,grey);x->PSSetShader(psc,0,0);x->VSSetShader(vst,0,0);x->HSSetShader(hs,0,0);x->DSSetShader(ds,0,0);x->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_3_CONTROL_POINT_PATCHLIST);rd.FillMode=D3D11_FILL_WIREFRAME;ID3D11RasterizerState*wf;d->CreateRasterizerState(&rd,&wf);x->RSSetState(wf);x->Draw(3,0);shot("tess",a.t,W);}}
 {ID3DBlob*vb=C("vsi","vs_5_0");ID3D11VertexShader*vi;d->CreateVertexShader(vb->GetBufferPointer(),vb->GetBufferSize(),0,&vi);D3D11_INPUT_ELEMENT_DESC el[]={{"POSITION",0,DXGI_FORMAT_R32G32B32_FLOAT,0,0,D3D11_INPUT_PER_VERTEX_DATA,0},{"COLOR",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,12,D3D11_INPUT_PER_VERTEX_DATA,0}};ID3D11InputLayout*il;h=d->CreateInputLayout(el,2,vb->GetBufferPointer(),vb->GetBufferSize(),&il);ID3D11Buffer*B=buf(28*1024,D3D11_BIND_VERTEX_BUFFER,D3D11_USAGE_DYNAMIC,D3D11_CPU_ACCESS_WRITE);unsigned short ix[]={0,1,2,2,1,3};ID3D11Buffer*I=buf(12,D3D11_BIND_INDEX_BUFFER,D3D11_USAGE_IMMUTABLE,0,0,0,ix);
 auto many=[&](Tex&t,int n){x->ClearRenderTargetView(t.r,grey);state(t,W);x->VSSetShader(vi,0,0);x->PSSetShader(psc,0,0);x->IASetInputLayout(il);x->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);UINT st=28,of=0;x->IASetVertexBuffers(0,1,&B,&st,&of);x->IASetIndexBuffer(I,DXGI_FORMAT_R16_UINT,0);for(int i=0;i<n;i++){D3D11_MAPPED_SUBRESOURCE m;int slot=i%256;x->Map(B,0,slot?D3D11_MAP_WRITE_NO_OVERWRITE:D3D11_MAP_WRITE_DISCARD,0,&m);float*p=(float*)m.pData+slot*28;for(int k=0;k<4;k++){float q[]={-1+(i%40)*.05f+(k&1)*.04f,-1+((i/40)%40)*.05f+(k>>1)*.04f,0,(i%11)/11.f,(i%13)/13.f,(i%17)/17.f,1};memcpy(p+k*7,q,28);}x->Unmap(B,0);x->DrawIndexed(6,0,slot*4);}};
 many(a,1600);shot("vertices",a.t,W);
 ID3D11Query*dj,*t0,*t1;D3D11_QUERY_DESC q1={D3D11_QUERY_TIMESTAMP_DISJOINT},q2={D3D11_QUERY_TIMESTAMP};d->CreateQuery(&q1,&dj);d->CreateQuery(&q2,&t0);d->CreateQuery(&q2,&t1);x->Begin(dj);x->End(t0);for(int i=0;i<20;i++)many(a,200);x->End(t1);x->End(dj);D3D11_QUERY_DATA_TIMESTAMP_DISJOINT jd;UINT64 T0=0,T1=0;while(x->GetData(dj,&jd,sizeof jd,0)==S_FALSE)Sleep(0);while(x->GetData(t0,&T0,8,0)==S_FALSE)Sleep(0);while(x->GetData(t1,&T1,8,0)==S_FALSE)Sleep(0);P("gpu time   %.3f ms%s\n",(T1-T0)*1e3/(double)jd.Frequency,jd.Disjoint?" (disjoint)":"");
 // speed: many small draws, shown in the window
 Tex big=mk(W,RT|SR);ID3D11Texture2D*bb;sc->GetBuffer(0,__uuidof(ID3D11Texture2D),(void**)&bb);ID3D11RenderTargetView*br;d->CreateRenderTargetView(bb,0,&br);double t=now();int fr=0;for(;now()-t<8;fr++){pump();many(big,12000);x->OMSetRenderTargets(1,&br,0);D3D11_VIEWPORT vp={0,0,640,480,0,1};x->RSSetViewports(1,&vp);x->VSSetShader(vs,0,0);x->PSSetShader(ps,0,0);x->PSSetShaderResources(0,1,&big.s);x->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);set(1,1,1,1,-1,-1,2,2);x->Draw(4,0);h=sc->Present(0,0);if(h){P("present %08lx\n",h);break;}}P("speed      %.1f fps at 12000 draws\n",fr/(now()-t));
 many(a,1600);shot("after",a.t,W);}
 // resources come and go
 {for(int i=0;i<400;i++){pump();Tex t=mk(512,RT|SR);state(t,512);x->ClearRenderTargetView(t.r,grey);set(1,1,1,1,-1,-1,2,2);x->Draw(4,0);state(a,W);x->PSSetShaderResources(0,1,&t.s);x->Draw(4,0);x->ClearState();t.t->Release();t.r->Release();t.s->Release();sc->Present(0,0);}shot("churn",a.t,W);}
 HRESULT rr=d->GetDeviceRemovedReason();P("removed %08lx\n",rr);P("done\n");fclose(F);ExitProcess(0);}
