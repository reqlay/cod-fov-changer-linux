.intel_syntax noprefix
.text
bo3_scale:
    movss xmm2, dword ptr [rip + scale]
    mulss xmm0, xmm2
    movss dword ptr [rbx + 0x131d70], xmm0
    movss dword ptr [rbx + 0x131d6c], xmm0
    movss xmm0, dword ptr [rbp + 0x28]
    mulss xmm0, xmm2
    movss dword ptr [rbx + 0x131d68], xmm0

    # Scale the tangent of the half-angle to match the projection
    fld1
    fld dword ptr [rbp + 0x18]
    fmul dword ptr [rip + radians]
    fptan
    fstp st(0)
    fmul dword ptr [rip + scale]
    fxch st(1)
    fpatan
    fmul dword ptr [rip + degrees]
    fstp dword ptr [rbp + 0x18]
    movss xmm1, dword ptr [rbp + 0x18]
    .byte 0xe9
    .long 0x1404dadd8 - (0x142efd600 + (. - bo3_scale) + 4)

.balign 4
radians: .float 0.008726646259971648
degrees: .float 114.59155902616465
scale:
