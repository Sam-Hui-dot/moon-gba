///|
/// ARM7TDMI processor operating modes (CPSR bits 4..0).
pub const MODE_USR : UInt32 = 0x10U

///|
pub const MODE_FIQ : UInt32 = 0x11U

///|
pub const MODE_IRQ : UInt32 = 0x12U

///|
pub const MODE_SVC : UInt32 = 0x13U

///|
pub const MODE_ABT : UInt32 = 0x17U

///|
pub const MODE_UND : UInt32 = 0x1BU

///|
pub const MODE_SYS : UInt32 = 0x1FU

///|
/// CPSR flag bit masks.
pub const FLAG_N : UInt32 = 0x80000000U

///|
pub const FLAG_Z : UInt32 = 0x40000000U

///|
pub const FLAG_C : UInt32 = 0x20000000U

///|
pub const FLAG_V : UInt32 = 0x10000000U

///|
pub const FLAG_I : UInt32 = 0x00000080U

///|
pub const FLAG_F : UInt32 = 0x00000040U

///|
pub const FLAG_T : UInt32 = 0x00000020U

///|
/// Abstract 32-bit memory bus interface used by the ARM7TDMI CPU core.
pub(open) trait MemoryBus {
  fn read8(Self, UInt32) -> UInt32
  fn read16(Self, UInt32) -> UInt32
  fn read32(Self, UInt32) -> UInt32
  fn write8(Self, UInt32, UInt32) -> Unit
  fn write16(Self, UInt32, UInt32) -> Unit
  fn write32(Self, UInt32, UInt32) -> Unit
  fn handle_swi(Self, Cpu, UInt32) -> Bool
}

///|
/// ARM7TDMI CPU state including 16 general-purpose registers, CPSR/SPSR, and
/// all 6 banked register sets (User/System, FIQ, IRQ, Supervisor, Abort, Undefined).
pub struct Cpu {
  r : FixedArray[UInt32]
  mut cpsr : UInt32
  mut spsr : UInt32
  bank_usr : FixedArray[UInt32] // R8..R14
  bank_fiq : FixedArray[UInt32] // R8..R14
  bank_irq : FixedArray[UInt32] // R13..R14
  bank_svc : FixedArray[UInt32] // R13..R14
  bank_abt : FixedArray[UInt32] // R13..R14
  bank_und : FixedArray[UInt32] // R13..R14
  mut spsr_fiq : UInt32
  mut spsr_irq : UInt32
  mut spsr_svc : UInt32
  mut spsr_abt : UInt32
  mut spsr_und : UInt32
  mut halted : Bool
  mut branched : Bool
  mut cycles : UInt64
}

///|
/// Create a new ARM7TDMI CPU initialized to GBA direct-boot post-BIOS state:
/// PC = 0x08000000, System mode (0x1F), SP_usr = 0x03007F00, SP_irq = 0x03007FA0, SP_svc = 0x03007FE0.
pub fn Cpu::new() -> Cpu {
  let r = FixedArray::make(16, 0U)
  r[13] = 0x03007F00U
  r[15] = 0x08000000U
  let bank_usr = FixedArray::make(7, 0U)
  bank_usr[5] = 0x03007F00U
  let bank_fiq = FixedArray::make(7, 0U)
  let bank_irq = FixedArray::make(2, 0U)
  bank_irq[0] = 0x03007FA0U
  let bank_svc = FixedArray::make(2, 0U)
  bank_svc[0] = 0x03007FE0U
  let bank_abt = FixedArray::make(2, 0U)
  let bank_und = FixedArray::make(2, 0U)
  {
    r,
    cpsr: MODE_SYS,
    spsr: 0U,
    bank_usr,
    bank_fiq,
    bank_irq,
    bank_svc,
    bank_abt,
    bank_und,
    spsr_fiq: 0U,
    spsr_irq: 0U,
    spsr_svc: 0U,
    spsr_abt: 0U,
    spsr_und: 0U,
    halted: false,
    branched: false,
    cycles: 0UL,
  }
}

///|
/// Reset CPU to GBA post-BIOS entry state at 0x08000000.
pub fn Cpu::reset(self : Cpu) -> Unit {
  for i = 0; i < 16; i = i + 1 {
    self.r[i] = 0U
  }
  self.r[13] = 0x03007F00U
  self.r[15] = 0x08000000U
  for i = 0; i < 7; i = i + 1 {
    self.bank_usr[i] = 0U
    self.bank_fiq[i] = 0U
  }
  self.bank_usr[5] = 0x03007F00U
  self.bank_irq[0] = 0x03007FA0U
  self.bank_irq[1] = 0U
  self.bank_svc[0] = 0x03007FE0U
  self.bank_svc[1] = 0U
  self.bank_abt[0] = 0U
  self.bank_abt[1] = 0U
  self.bank_und[0] = 0U
  self.bank_und[1] = 0U
  self.cpsr = MODE_SYS
  self.spsr = 0U
  self.spsr_fiq = 0U
  self.spsr_irq = 0U
  self.spsr_svc = 0U
  self.spsr_abt = 0U
  self.spsr_und = 0U
  self.halted = false
  self.branched = false
  self.cycles = 0UL
}

///|
pub fn Cpu::pc(self : Cpu) -> UInt32 {
  self.r[15]
}

///|
pub fn Cpu::is_thumb(self : Cpu) -> Bool {
  (self.cpsr & FLAG_T) != 0U
}

///|
pub fn Cpu::mode(self : Cpu) -> UInt32 {
  self.cpsr & 0x1FU
}

///|
pub fn Cpu::flag_n(self : Cpu) -> Bool {
  (self.cpsr & FLAG_N) != 0U
}

///|
pub fn Cpu::flag_z(self : Cpu) -> Bool {
  (self.cpsr & FLAG_Z) != 0U
}

///|
pub fn Cpu::flag_c(self : Cpu) -> Bool {
  (self.cpsr & FLAG_C) != 0U
}

///|
pub fn Cpu::flag_v(self : Cpu) -> Bool {
  (self.cpsr & FLAG_V) != 0U
}

///|
pub fn Cpu::set_nz(self : Cpu, val : UInt32) -> Unit {
  let mut c = self.cpsr & (FLAG_N | FLAG_Z).lnot()
  if (val & 0x80000000U) != 0U {
    c = c | FLAG_N
  }
  if val == 0U {
    c = c | FLAG_Z
  }
  self.cpsr = c
}

///|
pub fn Cpu::set_c(self : Cpu, carry : Bool) -> Unit {
  if carry {
    self.cpsr = self.cpsr | FLAG_C
  } else {
    self.cpsr = self.cpsr & FLAG_C.lnot()
  }
}

///|
pub fn Cpu::set_v(self : Cpu, overflow : Bool) -> Unit {
  if overflow {
    self.cpsr = self.cpsr | FLAG_V
  } else {
    self.cpsr = self.cpsr & FLAG_V.lnot()
  }
}

///|
/// Switch processor mode, saving current banked registers and loading target mode's bank.
pub fn Cpu::switch_mode(self : Cpu, new_mode : UInt32) -> Unit {
  let old_mode = self.cpsr & 0x1FU
  let target = new_mode & 0x1FU
  if old_mode == target {
    return
  }
  // Save outgoing mode registers
  match old_mode {
    0x11U => {
      for i = 0; i < 7; i = i + 1 {
        self.bank_fiq[i] = self.r[8 + i]
      }
      self.spsr_fiq = self.spsr
      for i = 0; i < 5; i = i + 1 {
        self.r[8 + i] = self.bank_usr[i]
      }
    }
    0x12U => {
      self.bank_irq[0] = self.r[13]
      self.bank_irq[1] = self.r[14]
      self.spsr_irq = self.spsr
    }
    0x13U => {
      self.bank_svc[0] = self.r[13]
      self.bank_svc[1] = self.r[14]
      self.spsr_svc = self.spsr
    }
    0x17U => {
      self.bank_abt[0] = self.r[13]
      self.bank_abt[1] = self.r[14]
      self.spsr_abt = self.spsr
    }
    0x1BU => {
      self.bank_und[0] = self.r[13]
      self.bank_und[1] = self.r[14]
      self.spsr_und = self.spsr
    }
    _ => {
      self.bank_usr[5] = self.r[13]
      self.bank_usr[6] = self.r[14]
    }
  }
  // Load incoming mode registers
  match target {
    0x11U => {
      for i = 0; i < 5; i = i + 1 {
        self.bank_usr[i] = self.r[8 + i]
      }
      for i = 0; i < 7; i = i + 1 {
        self.r[8 + i] = self.bank_fiq[i]
      }
      self.spsr = self.spsr_fiq
    }
    0x12U => {
      self.r[13] = self.bank_irq[0]
      self.r[14] = self.bank_irq[1]
      self.spsr = self.spsr_irq
    }
    0x13U => {
      self.r[13] = self.bank_svc[0]
      self.r[14] = self.bank_svc[1]
      self.spsr = self.spsr_svc
    }
    0x17U => {
      self.r[13] = self.bank_abt[0]
      self.r[14] = self.bank_abt[1]
      self.spsr = self.spsr_abt
    }
    0x1BU => {
      self.r[13] = self.bank_und[0]
      self.r[14] = self.bank_und[1]
      self.spsr = self.spsr_und
    }
    _ => {
      self.r[13] = self.bank_usr[5]
      self.r[14] = self.bank_usr[6]
      self.spsr = 0U
    }
  }
  self.cpsr = (self.cpsr & 0xFFFFFFE0U) | target
}

///|
/// Set CPSR with proper mode banking.
pub fn Cpu::set_cpsr(self : Cpu, val : UInt32) -> Unit {
  let clean = val & 0xF00000FFU
  let new_mode = clean & 0x1FU
  self.switch_mode(new_mode)
  self.cpsr = clean
}

///|
/// Restore CPSR from current mode's SPSR (no-op in User/System modes).
pub fn Cpu::restore_spsr(self : Cpu) -> Unit {
  let m = self.mode()
  if m != MODE_USR && m != MODE_SYS {
    self.set_cpsr(self.spsr)
  }
}

///|
/// Read a user-bank register (used by LDM/STM with S bit when R15 is not in list).
pub fn Cpu::read_user_reg(self : Cpu, idx : Int32) -> UInt32 {
  let m = self.mode()
  if idx < 8 || idx == 15 || m == MODE_USR || m == MODE_SYS {
    self.r[idx]
  } else if idx < 13 {
    if m == MODE_FIQ {
      self.bank_usr[idx - 8]
    } else {
      self.r[idx]
    }
  } else {
    self.bank_usr[idx - 8]
  }
}

///|
/// Write a user-bank register (used by LDM/STM with S bit when R15 is not in list).
pub fn Cpu::write_user_reg(self : Cpu, idx : Int32, val : UInt32) -> Unit {
  let m = self.mode()
  if idx < 8 || idx == 15 || m == MODE_USR || m == MODE_SYS {
    self.r[idx] = val
  } else if idx < 13 {
    if m == MODE_FIQ {
      self.bank_usr[idx - 8] = val
    } else {
      self.r[idx] = val
    }
  } else {
    self.bank_usr[idx - 8] = val
  }
}

///|
/// Trigger a hardware IRQ exception if CPSR.I == 0.
pub fn Cpu::trigger_irq(self : Cpu) -> Bool {
  self.halted = false
  if (self.cpsr & FLAG_I) != 0U {
    return false
  }
  let old_cpsr = self.cpsr
  let ret_addr = self.r[15] + 4U
  self.switch_mode(MODE_IRQ)
  self.spsr = old_cpsr
  self.r[14] = ret_addr
  self.cpsr = (self.cpsr & FLAG_T.lnot()) | FLAG_I
  self.r[15] = 0x00000018U
  true
}

///|
/// Trigger a hardware SWI exception (vector 0x00000008).
pub fn Cpu::trigger_swi_exception(self : Cpu, ret_addr : UInt32) -> Unit {
  let old_cpsr = self.cpsr
  self.switch_mode(MODE_SVC)
  self.spsr = old_cpsr
  self.r[14] = ret_addr
  self.cpsr = (self.cpsr & FLAG_T.lnot()) | FLAG_I
  self.r[15] = 0x00000008U
  self.branched = true
}

///|
/// Evaluate a 4-bit ARM condition code against current CPSR flags.
pub fn Cpu::check_cond(self : Cpu, cond : UInt32) -> Bool {
  let n = self.flag_n()
  let z = self.flag_z()
  let c = self.flag_c()
  let v = self.flag_v()
  match cond {
    0U => z // EQ
    1U => !z // NE
    2U => c // CS/HS
    3U => !c // CC/LO
    4U => n // MI
    5U => !n // PL
    6U => v // VS
    7U => !v // VC
    8U => c && !z // HI
    9U => !c || z // LS
    10U => n == v // GE
    11U => n != v // LT
    12U => !z && n == v // GT
    13U => z || n != v // LE
    14U => true // AL
    _ => false // NV (ARMv4T never executes)
  }
}

///|
/// Rotate right 32-bit unsigned value by `amt` (0..31).
pub fn ror32(val : UInt32, amt : Int32) -> UInt32 {
  let s = amt & 31
  if s == 0 {
    val
  } else {
    (val >> s) | (val << (32 - s))
  }
}

///|
/// Arithmetic shift right 32-bit unsigned value by `amt` (0..31).
pub fn asr32(val : UInt32, amt : Int32) -> UInt32 {
  let s = amt & 31
  if s == 0 {
    val
  } else {
    (val.reinterpret_as_int() >> s).reinterpret_as_uint()
  }
}

///|
/// Execute one instruction (ARM or Thumb) on the given memory bus and return cycles consumed.
pub fn[B : MemoryBus] Cpu::step(self : Cpu, bus : B) -> Int32 {
  if self.halted {
    self.cycles += 1UL
    return 1
  }
  self.branched = false
  let cycles = if self.is_thumb() {
    let pc = self.r[15] & 0xFFFFFFFEU
    self.r[15] = pc
    let opcode = bus.read16(pc)
    let c = self.exec_thumb(bus, opcode, pc)
    if !self.branched {
      self.r[15] = pc + 2U
    }
    c
  } else {
    let pc = self.r[15] & 0xFFFFFFFCU
    self.r[15] = pc
    let opcode = bus.read32(pc)
    let c = self.exec_arm(bus, opcode, pc)
    if !self.branched {
      self.r[15] = pc + 4U
    }
    c
  }
  self.cycles += cycles.to_uint64()
  cycles
}

///|
/// Format a 32-bit unsigned integer as 8-digit uppercase hex.
pub fn hex32(v : UInt32) -> String {
  let digits = "0123456789ABCDEF"
  let sb = StringBuilder()
  for i = 7; i >= 0; i = i - 1 {
    let nib = ((v >> (i * 4)) & 0xFU).reinterpret_as_int()
    sb.write_char(digits[nib].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Format a 16-bit unsigned integer as 4-digit uppercase hex.
pub fn hex16(v : UInt32) -> String {
  let digits = "0123456789ABCDEF"
  let sb = StringBuilder()
  for i = 3; i >= 0; i = i - 1 {
    let nib = ((v >> (i * 4)) & 0xFU).reinterpret_as_int()
    sb.write_char(digits[nib].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Minimal flat RAM bus for standalone CPU unit tests.
pub struct SimpleBus {
  mem : FixedArray[Byte]
  base : UInt32
}

///|
pub fn SimpleBus::new(size : Int32, base~ : UInt32 = 0x08000000U) -> SimpleBus {
  { mem: FixedArray::make(size, b'\x00'), base, }
}

///|
fn SimpleBus::offset(self : SimpleBus, addr : UInt32) -> Int32 {
  let diff = (addr - self.base).reinterpret_as_int()
  if diff >= 0 && diff < self.mem.length() {
    diff
  } else {
    -1
  }
}

///|
pub extend SimpleBus with MemoryBus::{
  read8,
  read16,
  read32,
  write8,
  write16,
  write32,
  handle_swi,
}

///|
pub impl MemoryBus for SimpleBus with fn read8(self, addr) {
  let off = self.offset(addr)
  if off >= 0 {
    self.mem[off].to_int().reinterpret_as_uint()
  } else {
    0U
  }
}

///|
pub impl MemoryBus for SimpleBus with fn read16(self, addr) {
  let a = addr & 0xFFFFFFFEU
  let lo = self.read8(a)
  let hi = self.read8(a + 1U)
  lo | (hi << 8)
}

///|
pub impl MemoryBus for SimpleBus with fn read32(self, addr) {
  let a = addr & 0xFFFFFFFCU
  let b0 = self.read8(a)
  let b1 = self.read8(a + 1U)
  let b2 = self.read8(a + 2U)
  let b3 = self.read8(a + 3U)
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
pub impl MemoryBus for SimpleBus with fn write8(self, addr, val) {
  let off = self.offset(addr)
  if off >= 0 {
    self.mem[off] = (val & 0xFFU).reinterpret_as_int().to_byte()
  }
}

///|
pub impl MemoryBus for SimpleBus with fn write16(self, addr, val) {
  let a = addr & 0xFFFFFFFEU
  self.write8(a, val & 0xFFU)
  self.write8(a + 1U, (val >> 8) & 0xFFU)
}

///|
pub impl MemoryBus for SimpleBus with fn write32(self, addr, val) {
  let a = addr & 0xFFFFFFFCU
  self.write8(a, val & 0xFFU)
  self.write8(a + 1U, (val >> 8) & 0xFFU)
  self.write8(a + 2U, (val >> 16) & 0xFFU)
  self.write8(a + 3U, (val >> 24) & 0xFFU)
}

///|
pub impl MemoryBus for SimpleBus with fn handle_swi(_self, _cpu, _comment) {
  false
}
