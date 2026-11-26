///|
test "arm: data processing, barrel shifter, multiply, and memory rotation" {
  let bus = @moon-gba.SimpleBus::new(4096)
  let cpu = @moon-gba.Cpu::new()
  let base = 0x08000000U
  // MOV R0, #10 (0xE3A0000A)
  bus.write32(base + 0U, 0xE3A0000AU)
  // MOV R1, #32 (0xE3A01020)
  bus.write32(base + 4U, 0xE3A01020U)
  // ADD R2, R0, R1 (0xE0802001) -> 42
  bus.write32(base + 8U, 0xE0802001U)
  // MUL R3, R0, R2 (0xE0030290) -> 420
  bus.write32(base + 12U, 0xE0030290U)
  // SUBS R4, R0, R1 (0xE2504020 is imm; use reg: 0xE0504001) -> -22, N=1, C=0
  bus.write32(base + 16U, 0xE0504001U)
  // STR R3, [R5] where R5 = base + 0x100
  cpu.r[5] = base + 0x100U
  bus.write32(base + 20U, 0xE5853000U)
  // LDR R6, [R5, #1] -> unaligned rotate right by 8
  bus.write32(base + 24U, 0xE5956001U)

  for _i = 0; _i < 7; _i = _i + 1 {
    let _ = cpu.step(bus)
  }
  assert_eq(cpu.r[0], 10U)
  assert_eq(cpu.r[1], 32U)
  assert_eq(cpu.r[2], 42U)
  assert_eq(cpu.r[3], 420U)
  assert_eq(cpu.r[4], 0xFFFFFFEAU)
  assert_eq(cpu.flag_n(), true)
  assert_eq(cpu.flag_c(), false)
  assert_eq(cpu.r[6], @moon-gba.ror32(420U, 8))
}

///|
test "arm and thumb: BX state transition, push/pop, and disassembler" {
  let bus = @moon-gba.SimpleBus::new(4096)
  let cpu = @moon-gba.Cpu::new()
  let base = 0x08000000U
  cpu.r[13] = base + 0x800U
  // ARM: ADD R0, PC, #1 (PC+8 = base+8 -> target base+9 = Thumb at base+8)
  // E28F0001 -> R0 = base + 9
  bus.write32(base + 0U, 0xE28F0001U)
  // ARM: BX R0 (0xE12FFF10)
  bus.write32(base + 4U, 0xE12FFF10U)
  // Thumb @ base+8: MOV R1, #0x55 (0x2155)
  bus.write16(base + 8U, 0x2155U)
  // Thumb @ base+10: ADD R1, #0x11 (0x3111) -> 0x66
  bus.write16(base + 10U, 0x3111U)
  // Thumb @ base+12: PUSH {R1} (0xB402)
  bus.write16(base + 12U, 0xB402U)
  // Thumb @ base+14: POP {R2} (0xBC04)
  bus.write16(base + 14U, 0xBC04U)

  let _ = cpu.step(bus)
  let _ = cpu.step(bus)
  assert_eq(cpu.is_thumb(), true)
  assert_eq(cpu.pc(), base + 8U)
  for _i = 0; _i < 4; _i = _i + 1 {
    let _ = cpu.step(bus)
  }
  assert_eq(cpu.r[1], 0x66U)
  assert_eq(cpu.r[2], 0x66U)
  assert_eq(@moon-gba.disassemble_arm(0xE12FFF10U, base + 4U), "bx r0")
  assert_eq(@moon-gba.disassemble_thumb(0x2155U, base + 8U), "mov r1, #0x0055")
}

///|
test "arm: banked mode switching and MSR/MRS" {
  let cpu = @moon-gba.Cpu::new()
  cpu.r[13] = 0x03007F00U
  cpu.switch_mode(@moon-gba.MODE_IRQ)
  assert_eq(cpu.r[13], 0x03007FA0U)
  cpu.r[14] = 0x08001234U
  cpu.switch_mode(@moon-gba.MODE_SYS)
  assert_eq(cpu.r[13], 0x03007F00U)
  cpu.switch_mode(@moon-gba.MODE_IRQ)
  assert_eq(cpu.r[14], 0x08001234U)
}
