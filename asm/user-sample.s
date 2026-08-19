.global _start
.section .text

# Standalone LoongArch32R smoke program.  It deliberately uses only the
# supported base instructions and returns through ra when the harness invokes
# it as a user program.
_start:
    addi.w  $t0, $zero, 1
    addi.w  $t1, $zero, 1
    lu12i.w $a0, -0x7fc00      # 0x80400000
    addi.w  $a1, $a0, 0x20

loop:
    add.w   $t2, $t0, $t1
    addi.w  $t0, $t1, 0
    addi.w  $t1, $t2, 0
    st.w    $t2, $a0, 0
    addi.w  $a0, $a0, 4
    bne     $a0, $a1, loop

    jirl    $zero, $ra, 0
