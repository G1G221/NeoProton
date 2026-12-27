/* SPDX-License-Identifier: GPL-3.0-or-later
 * x87 math in 64-bit code must leave all other registers alone (a FEX fault crashed every Godot game). Prints PASS or
 * the registers that changed. */
#include <stdio.h>
typedef unsigned long long u;
u seen[16], keep[16]; double x = 0.7, y = 0.4, res;
__asm__(".lcomm bcd,16\n.lcomm num2,16\n.data\nnum: .long 5\n.text\n");
#define T(n, ins) void t_##n(void); __asm__(".globl t_" #n "\nt_" #n ":\n" SAVE LOAD "fldl y(%rip)\nfldl x(%rip)\n" ins "\n" STORE "fstpl res(%rip)\nfninit\n" BACK "ret\n");
#define SAVE "mov %rax,keep+0(%rip)\nmov %rbx,keep+8(%rip)\nmov %rcx,keep+16(%rip)\nmov %rdx,keep+24(%rip)\nmov %rsi,keep+32(%rip)\nmov %rdi,keep+40(%rip)\nmov %rbp,keep+48(%rip)\nmov %r8,keep+56(%rip)\nmov %r9,keep+64(%rip)\nmov %r10,keep+72(%rip)\nmov %r11,keep+80(%rip)\nmov %r12,keep+88(%rip)\nmov %r13,keep+96(%rip)\nmov %r14,keep+104(%rip)\nmov %r15,keep+112(%rip)\n"
#define LOAD "mov $0x15a5a5a5a5a5a5a,%rax\nmov $0x25a5a5a5a5a5a5a,%rbx\nmov $0x35a5a5a5a5a5a5a,%rcx\nmov $0x45a5a5a5a5a5a5a,%rdx\nmov $0x55a5a5a5a5a5a5a,%rsi\nmov $0x65a5a5a5a5a5a5a,%rdi\nmov $0x75a5a5a5a5a5a5a,%rbp\nmov $0x85a5a5a5a5a5a5a,%r8\nmov $0x95a5a5a5a5a5a5a,%r9\nmov $0xa5a5a5a5a5a5a5a,%r10\nmov $0xb5a5a5a5a5a5a5a,%r11\nmov $0xc5a5a5a5a5a5a5a,%r12\nmov $0xd5a5a5a5a5a5a5a,%r13\nmov $0xe5a5a5a5a5a5a5a,%r14\nmov $0xf5a5a5a5a5a5a5a,%r15\n"
#define STORE "mov %rax,seen+0(%rip)\nmov %rbx,seen+8(%rip)\nmov %rcx,seen+16(%rip)\nmov %rdx,seen+24(%rip)\nmov %rsi,seen+32(%rip)\nmov %rdi,seen+40(%rip)\nmov %rbp,seen+48(%rip)\nmov %r8,seen+56(%rip)\nmov %r9,seen+64(%rip)\nmov %r10,seen+72(%rip)\nmov %r11,seen+80(%rip)\nmov %r12,seen+88(%rip)\nmov %r13,seen+96(%rip)\nmov %r14,seen+104(%rip)\nmov %r15,seen+112(%rip)\n"
#define BACK "mov keep+0(%rip),%rax\nmov keep+8(%rip),%rbx\nmov keep+16(%rip),%rcx\nmov keep+24(%rip),%rdx\nmov keep+32(%rip),%rsi\nmov keep+40(%rip),%rdi\nmov keep+48(%rip),%rbp\nmov keep+56(%rip),%r8\nmov keep+64(%rip),%r9\nmov keep+72(%rip),%r10\nmov keep+80(%rip),%r11\nmov keep+88(%rip),%r12\nmov keep+96(%rip),%r13\nmov keep+104(%rip),%r14\nmov keep+112(%rip),%r15\n"
T(fsin, "fsin")
T(fcos, "fcos")
T(fptan, "fptan\nfstp %st(0)")
T(fpatan, "fpatan")
T(fyl2x, "fyl2x")
T(fyl2xp1, "fyl2xp1")
T(f2xm1, "f2xm1")
T(fsincos, "fsincos\nfstp %st(0)")
T(fprem, "fprem")
T(fprem1, "fprem1")
T(fscale, "fscale")
T(fsqrt, "fsqrt")
T(faddp, "faddp")
T(fdivp, "fdivp")
T(fmulp, "fmulp")
T(frndint, "frndint")
T(fbstp, "fld %st(0)\nfbstp bcd(%rip)")
T(fild, "fildl num(%rip)\nfaddp")
T(fistp, "fld %st(0)\nfistpl num2(%rip)")
T(fcomi, "fcomi %st(1)")
static const char *const reg[] = {"rax","rbx","rcx","rdx","rsi","rdi","rbp","r8","r9","r10","r11","r12","r13","r14","r15"};
static const struct { const char *name; void (*fn)(void); } all[] = {{"fsin", t_fsin},{"fcos", t_fcos},{"fptan", t_fptan},{"fpatan", t_fpatan},{"fyl2x", t_fyl2x},{"fyl2xp1", t_fyl2xp1},{"f2xm1", t_f2xm1},{"fsincos", t_fsincos},{"fprem", t_fprem},{"fprem1", t_fprem1},{"fscale", t_fscale},{"fsqrt", t_fsqrt},{"faddp", t_faddp},{"fdivp", t_fdivp},{"fmulp", t_fmulp},{"frndint", t_frndint},{"fbstp", t_fbstp},{"fild", t_fild},{"fistp", t_fistp},{"fcomi", t_fcomi}};
int main(void)
{
    int fails = 0; setvbuf(stdout, 0, _IONBF, 0);
    for (int k = 0; k < (int)(sizeof(all) / sizeof(all[0])); k++) {
        volatile u got[16]; int bad = 0;
        all[k].fn(); for (int i = 0; i < 15; i++) got[i] = seen[i];
        printf("%s = %.6f", all[k].name, res);
        for (int i = 0; i < 15; i++) if (got[i] != ((u)(i + 1) << 56 | 0x5a5a5a5a5a5a5aull)) { printf("  %s changed to %llx", reg[i], got[i]); bad = 1; }
        puts(bad ? "" : "  ok"); fails += bad;
    }
    printf(fails ? "FAIL %d\n" : "PASS\n", fails); return fails != 0;
}
