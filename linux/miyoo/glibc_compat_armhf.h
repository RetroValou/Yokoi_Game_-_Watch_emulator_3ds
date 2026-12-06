/* Keep armhf builds on glibc 2.28 (Miyoo Mini): glibc 2.29 added new versions of
   these libm functions, so bind to the original armhf ones instead. */
#if defined(__arm__) && defined(__linux__) && !defined(__ASSEMBLER__)
__asm__(".symver exp,exp@GLIBC_2.4");
__asm__(".symver log,log@GLIBC_2.4");
__asm__(".symver pow,pow@GLIBC_2.4");
__asm__(".symver exp2,exp2@GLIBC_2.4");
__asm__(".symver log2,log2@GLIBC_2.4");
#endif
