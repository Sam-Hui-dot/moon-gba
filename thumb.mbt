///|
fn Cpu::read_thumb_reg(self : Cpu, idx : Int32, pc : UInt32) -> UInt32 {
  if idx == 15 {
    pc + 4U
  } else {
    self.r[idx]
  }
}

///|
fn Cpu::write_thumb_reg(self : Cpu, idx : Int32, val : UInt32) -> Unit {
  if idx == 15 {
    self.r[15] = val & 0xFFFFFFFEU
    self.branched = true
  } else {
    self.r[idx] = val
  }
}

///|
/// Execute one 16-bit Thumb instruction at `pc` and return approximate cycle count.
pub fn[B : MemoryBus] Cpu::exec_thumb(
  self : Cpu,
  bus : B,
  op : UInt32,
  pc : UInt32,
) -> Int32 {
  let top3 = (op >> 13) & 7U
  match top3 {
    0U => {
      // Format 1: Move shifted register / Format 2: Add/subtract
      let sub = (op >> 11) & 3U
      if sub == 3U {
        // Format 2: Add/subtract
        let is_imm = ((op >> 10) & 1U) != 0U
        let is_sub = ((op >> 9) & 1U) != 0U
        let rn_imm = ((op >> 6) & 7U).reinterpret_as_int()
        let rs = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let a = self.r[rs]
        let b = if is_imm {
          rn_imm.reinterpret_as_uint()
        } else {
          self.r[rn_imm]
        }
        let (res, c, v) = if is_sub {
          alu_sub(a, b, true)
        } else {
          alu_add(a, b, false)
        }
        self.r[rd] = res
        self.set_nz(res)
        self.set_c(c)
        self.set_v(v)
        1
      } else {
        // Format 1: Move shifted register (LSL, LSR, ASR)
        let amt = ((op >> 6) & 0x1FU).reinterpret_as_int()
        let rs = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let (res, c) = barrel_shift_imm(self.r[rs], sub, amt, self.flag_c())
        self.r[rd] = res
        self.set_nz(res)
        self.set_c(c)
        1
      }
    }
    1U => {
      // Format 3: Move/compare/add/subtract immediate
      let kind = (op >> 11) & 3U
      let rd = ((op >> 8) & 7U).reinterpret_as_int()
      let imm = op & 0xFFU
      match kind {
        0U => {
          // MOV
          self.r[rd] = imm
          self.set_nz(imm)
        }
        1U => {
          // CMP
          let (res, c, v) = alu_sub(self.r[rd], imm, true)
          self.set_nz(res)
          self.set_c(c)
          self.set_v(v)
        }
        2U => {
          // ADD
          let (res, c, v) = alu_add(self.r[rd], imm, false)
          self.r[rd] = res
          self.set_nz(res)
          self.set_c(c)
          self.set_v(v)
        }
        _ => {
          // SUB
          let (res, c, v) = alu_sub(self.r[rd], imm, true)
          self.r[rd] = res
          self.set_nz(res)
          self.set_c(c)
          self.set_v(v)
        }
      }
      1
    }
    2U =>
      if ((op >> 10) & 7U) == 0U {
        // Format 4: ALU operations
        self.exec_thumb_alu(op)
      } else if ((op >> 10) & 7U) == 1U {
        // Format 5: Hi register operations / Branch exchange
        self.exec_thumb_hireg(op, pc)
      } else if ((op >> 11) & 3U) == 1U {
        // Format 6: PC-relative load
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let imm = (op & 0xFFU) << 2
        let addr = ((pc + 4U) & 0xFFFFFFFCU) + imm
        self.r[rd] = bus.read32(addr)
        3
      } else if ((op >> 9) & 1U) == 0U {
        // Format 7: Load/store with register offset
        let load = ((op >> 11) & 1U) != 0U
        let byte_mode = ((op >> 10) & 1U) != 0U
        let ro = ((op >> 6) & 7U).reinterpret_as_int()
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let addr = self.r[rb] + self.r[ro]
        if load {
          self.r[rd] = if byte_mode {
            bus.read8(addr)
          } else {
            load32_rot(bus, addr)
          }
          3
        } else {
          if byte_mode {
            bus.write8(addr, self.r[rd] & 0xFFU)
          } else {
            bus.write32(addr & 0xFFFFFFFCU, self.r[rd])
          }
          2
        }
      } else {
        // Format 8: Load/store sign-extended byte/halfword
        let h_flag = ((op >> 11) & 1U) != 0U
        let s_flag = ((op >> 10) & 1U) != 0U
        let ro = ((op >> 6) & 7U).reinterpret_as_int()
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let addr = self.r[rb] + self.r[ro]
        if !s_flag && !h_flag {
          // STRH
          bus.write16(addr & 0xFFFFFFFEU, self.r[rd] & 0xFFFFU)
          2
        } else if !s_flag && h_flag {
          // LDRH
          self.r[rd] = load16_rot(bus, addr)
          3
        } else if s_flag && !h_flag {
          // LDSB
          self.r[rd] = load_s8(bus, addr)
          3
        } else {
          // LDSH
          self.r[rd] = load_s16(bus, addr)
          3
        }
      }
    3U => {
      // Format 9: Load/store with immediate offset
      let byte_mode = ((op >> 12) & 1U) != 0U
      let load = ((op >> 11) & 1U) != 0U
      let off5 = (op >> 6) & 0x1FU
      let rb = ((op >> 3) & 7U).reinterpret_as_int()
      let rd = (op & 7U).reinterpret_as_int()
      let addr = self.r[rb] + (if byte_mode { off5 } else { off5 << 2 })
      if load {
        self.r[rd] = if byte_mode {
          bus.read8(addr)
        } else {
          load32_rot(bus, addr)
        }
        3
      } else {
        if byte_mode {
          bus.write8(addr, self.r[rd] & 0xFFU)
        } else {
          bus.write32(addr & 0xFFFFFFFCU, self.r[rd])
        }
        2
      }
    }
    4U =>
      if ((op >> 12) & 1U) == 0U {
        // Format 10: Load/store halfword
        let load = ((op >> 11) & 1U) != 0U
        let off = ((op >> 6) & 0x1FU) << 1
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let addr = self.r[rb] + off
        if load {
          self.r[rd] = load16_rot(bus, addr)
          3
        } else {
          bus.write16(addr & 0xFFFFFFFEU, self.r[rd] & 0xFFFFU)
          2
        }
      } else {
        // Format 11: SP-relative load/store
        let load = ((op >> 11) & 1U) != 0U
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let imm = (op & 0xFFU) << 2
        let addr = self.r[13] + imm
        if load {
          self.r[rd] = load32_rot(bus, addr)
          3
        } else {
          bus.write32(addr & 0xFFFFFFFCU, self.r[rd])
          2
        }
      }
    5U =>
      if ((op >> 12) & 1U) == 0U {
        // Format 12: Load address (ADD Rd, PC/SP, #imm)
        let use_sp = ((op >> 11) & 1U) != 0U
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let imm = (op & 0xFFU) << 2
        let base = if use_sp { self.r[13] } else { (pc + 4U) & 0xFFFFFFFCU }
        self.r[rd] = base + imm
        1
      } else if ((op >> 8) & 0xFU) == 0U {
        // Format 13: Add offset to stack pointer
        let neg = ((op >> 7) & 1U) != 0U
        let imm = (op & 0x7FU) << 2
        if neg {
          self.r[13] = self.r[13] - imm
        } else {
          self.r[13] = self.r[13] + imm
        }
        1
      } else {
        // Format 14: Push/pop registers
        let load = ((op >> 11) & 1U) != 0U
        let pc_lr = ((op >> 8) & 1U) != 0U
        let rlist = op & 0xFFU
        let mut count = 0
        if load {
          // POP
          let mut sp = self.r[13] & 0xFFFFFFFCU
          for i = 0; i < 8; i = i + 1 {
            if ((rlist >> i) & 1U) != 0U {
              self.r[i] = bus.read32(sp)
              sp = sp + 4U
              count += 1
            }
          }
          if pc_lr {
            let v = bus.read32(sp)
            sp = sp + 4U
            count += 1
            self.write_thumb_reg(15, v)
          }
          self.r[13] = sp
          count + 2
        } else {
          // PUSH
          for i = 0; i < 8; i = i + 1 {
            if ((rlist >> i) & 1U) != 0U {
              count += 1
            }
          }
          if pc_lr {
            count += 1
          }
          let new_sp = self.r[13] - (count * 4).reinterpret_as_uint()
          let mut cur = new_sp & 0xFFFFFFFCU
          for i = 0; i < 8; i = i + 1 {
            if ((rlist >> i) & 1U) != 0U {
              bus.write32(cur, self.r[i])
              cur = cur + 4U
            }
          }
          if pc_lr {
            bus.write32(cur, self.r[14])
          }
          self.r[13] = new_sp
          count + 1
        }
      }
    6U =>
      if ((op >> 12) & 1U) == 0U {
        // Format 15: Multiple load/store (STMIA / LDMIA)
        let load = ((op >> 11) & 1U) != 0U
        let rb = ((op >> 8) & 7U).reinterpret_as_int()
        let rlist = op & 0xFFU
        let base = self.r[rb]
        if rlist == 0U {
          // Empty rlist quirk
          if load {
            self.write_thumb_reg(15, bus.read32(base & 0xFFFFFFFCU))
          } else {
            bus.write32(base & 0xFFFFFFFCU, pc + 6U)
          }
          self.r[rb] = base + 0x40U
          return 4
        }
        let mut count = 0
        let mut first_reg = -1
        for i = 0; i < 8; i = i + 1 {
          if ((rlist >> i) & 1U) != 0U {
            if first_reg < 0 {
              first_reg = i
            }
            count += 1
          }
        }
        let final_base = base + (count * 4).reinterpret_as_uint()
        let rb_in_list = ((rlist >> rb) & 1U) != 0U
        let mut cur = base & 0xFFFFFFFCU
        if load {
          if !rb_in_list {
            self.r[rb] = final_base
          }
          for i = 0; i < 8; i = i + 1 {
            if ((rlist >> i) & 1U) != 0U {
              self.r[i] = bus.read32(cur)
              cur = cur + 4U
            }
          }
          count + 2
        } else {
          for i = 0; i < 8; i = i + 1 {
            if ((rlist >> i) & 1U) != 0U {
              let v = if i == rb && first_reg != rb {
                final_base
              } else {
                self.r[i]
              }
              bus.write32(cur, v)
              cur = cur + 4U
            }
          }
          self.r[rb] = final_base
          count + 1
        }
      } else {
        let cond = (op >> 8) & 0xFU
        if cond == 15U {
          // Format 17: Software Interrupt (SWI)
          let comment = op & 0xFFU
          if !bus.handle_swi(self, comment) {
            self.trigger_swi_exception(pc + 2U)
          }
          3
        } else if cond < 14U {
          // Format 16: Conditional branch
          if self.check_cond(cond) {
            let mut off = op & 0xFFU
            if (off & 0x80U) != 0U {
              off = off | 0xFFFFFF00U
            }
            self.r[15] = (pc + 4U + (off << 1)) & 0xFFFFFFFEU
            self.branched = true
            3
          } else {
            1
          }
        } else {
          1
        }
      }
    _ => {
      // Format 18: Unconditional branch / Format 19: Long branch with link
      let sub = (op >> 11) & 3U
      match sub {
        0U => {
          // B
          let mut off = op & 0x7FFU
          if (off & 0x400U) != 0U {
            off = off | 0xFFFFF800U
          }
          self.r[15] = (pc + 4U + (off << 1)) & 0xFFFFFFFEU
          self.branched = true
          3
        }
        2U => {
          // BL prefix (H=0)
          let mut off = op & 0x7FFU
          if (off & 0x400U) != 0U {
            off = off | 0xFFFFF800U
          }
          self.r[14] = pc + 4U + (off << 12)
          1
        }
        3U => {
          // BL suffix (H=1)
          let off = op & 0x7FFU
          let target = self.r[14] + (off << 1)
          self.r[14] = (pc + 2U) | 1U
          self.r[15] = target & 0xFFFFFFFEU
          self.branched = true
          3
        }
        _ => 1
      }
    }
  }
}

///|
fn Cpu::exec_thumb_alu(self : Cpu, op : UInt32) -> Int32 {
  let alu_op = (op >> 6) & 0xFU
  let rs = ((op >> 3) & 7U).reinterpret_as_int()
  let rd = (op & 7U).reinterpret_as_int()
  let a = self.r[rd]
  let b = self.r[rs]
  let old_c = self.flag_c()

  match alu_op {
    0U => {
      // AND
      let res = a & b
      self.r[rd] = res
      self.set_nz(res)
    }
    1U => {
      // EOR
      let res = a ^ b
      self.r[rd] = res
      self.set_nz(res)
    }
    2U => {
      // LSL
      let (res, c) = barrel_shift_reg(
        a,
        0U,
        (b & 0xFFU).reinterpret_as_int(),
        old_c,
      )
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
    }
    3U => {
      // LSR
      let (res, c) = barrel_shift_reg(
        a,
        1U,
        (b & 0xFFU).reinterpret_as_int(),
        old_c,
      )
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
    }
    4U => {
      // ASR
      let (res, c) = barrel_shift_reg(
        a,
        2U,
        (b & 0xFFU).reinterpret_as_int(),
        old_c,
      )
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
    }
    5U => {
      // ADC
      let (res, c, v) = alu_add(a, b, old_c)
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
    }
    6U => {
      // SBC
      let (res, c, v) = alu_sub(a, b, old_c)
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
    }
    7U => {
      // ROR
      let (res, c) = barrel_shift_reg(
        a,
        3U,
        (b & 0xFFU).reinterpret_as_int(),
        old_c,
      )
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
    }
    8U =>
      // TST
      self.set_nz(a & b)
    9U => {
      // NEG (0 - Rs)
      let (res, c, v) = alu_sub(0U, b, true)
      self.r[rd] = res
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
    }
    10U => {
      // CMP
      let (res, c, v) = alu_sub(a, b, true)
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
    }
    11U => {
      // CMN
      let (res, c, v) = alu_add(a, b, false)
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
    }
    12U => {
      // ORR
      let res = a | b
      self.r[rd] = res
      self.set_nz(res)
    }
    13U => {
      // MUL
      let res = a * b
      self.r[rd] = res
      self.set_nz(res)
      return 3
    }
    14U => {
      // BIC
      let res = a & b.lnot()
      self.r[rd] = res
      self.set_nz(res)
    }
    _ => {
      // MVN
      let res = b.lnot()
      self.r[rd] = res
      self.set_nz(res)
    }
  }
  1
}

///|
fn Cpu::exec_thumb_hireg(self : Cpu, op : UInt32, pc : UInt32) -> Int32 {
  let kind = (op >> 8) & 3U
  let h1 = ((op >> 7) & 1U).reinterpret_as_int()
  let h2 = ((op >> 6) & 1U).reinterpret_as_int()
  let rs = (h2 << 3) | ((op >> 3) & 7U).reinterpret_as_int()
  let rd = (h1 << 3) | (op & 7U).reinterpret_as_int()
  let b = self.read_thumb_reg(rs, pc)
  match kind {
    0U => {
      // ADD
      let a = self.read_thumb_reg(rd, pc)
      self.write_thumb_reg(rd, a + b)
      1
    }
    1U => {
      // CMP
      let a = self.read_thumb_reg(rd, pc)
      let (res, c, v) = alu_sub(a, b, true)
      self.set_nz(res)
      self.set_c(c)
      self.set_v(v)
      1
    }
    2U => {
      // MOV
      self.write_thumb_reg(rd, b)
      1
    }
    _ => {
      // BX
      if (b & 1U) != 0U {
        self.cpsr = self.cpsr | FLAG_T
        self.r[15] = b & 0xFFFFFFFEU
      } else {
        self.cpsr = self.cpsr & FLAG_T.lnot()
        self.r[15] = b & 0xFFFFFFFCU
      }
      self.branched = true
      3
    }
  }
}
