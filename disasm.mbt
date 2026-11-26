///|
fn cond_suffix(cond : UInt32) -> String {
  match cond {
    0U => "eq"
    1U => "ne"
    2U => "cs"
    3U => "cc"
    4U => "mi"
    5U => "pl"
    6U => "vs"
    7U => "vc"
    8U => "hi"
    9U => "ls"
    10U => "ge"
    11U => "lt"
    12U => "gt"
    13U => "le"
    14U => ""
    _ => "nv"
  }
}

///|
fn reg_name(idx : Int32) -> String {
  match idx {
    13 => "sp"
    14 => "lr"
    15 => "pc"
    _ => "r\{idx}"
  }
}

///|
fn shift_name(t : UInt32) -> String {
  match t {
    0U => "lsl"
    1U => "lsr"
    2U => "asr"
    _ => "ror"
  }
}

///|
fn format_rlist(mask : UInt32, extra : String) -> String {
  let sb = StringBuilder()
  sb.write_char('{')
  let mut first = true
  for i = 0; i < 16; i = i + 1 {
    if ((mask >> i) & 1U) != 0U {
      if !first {
        sb.write_string(", ")
      }
      sb.write_string(reg_name(i))
      first = false
    }
  }
  if extra.length() > 0 {
    if !first {
      sb.write_string(", ")
    }
    sb.write_string(extra)
  }
  sb.write_char('}')
  sb.to_string()
}

///|
/// Disassemble a single 32-bit ARM instruction at address `pc`.
pub fn disassemble_arm(op : UInt32, pc : UInt32) -> String {
  let cond = cond_suffix((op >> 28) & 0xFU)
  if (op & 0x0FFFFFF0U) == 0x012FFF10U {
    let rn = (op & 0xFU).reinterpret_as_int()
    return "bx\{cond} \{reg_name(rn)}"
  }
  if (op & 0x0FB00FF0U) == 0x01000090U {
    let b = if ((op >> 22) & 1U) != 0U { "b" } else { "" }
    let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    return "swp\{cond}\{b} \{reg_name(rd)}, \{reg_name(rm)}, [\{reg_name(rn)}]"
  }
  if (op & 0x0FC000F0U) == 0x00000090U {
    let acc = ((op >> 21) & 1U) != 0U
    let s = if ((op >> 20) & 1U) != 0U { "s" } else { "" }
    let rd = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rn = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rs = ((op >> 8) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    if acc {
      return "mla\{cond}\{s} \{reg_name(rd)}, \{reg_name(rm)}, \{reg_name(rs)}, \{reg_name(rn)}"
    } else {
      return "mul\{cond}\{s} \{reg_name(rd)}, \{reg_name(rm)}, \{reg_name(rs)}"
    }
  }
  if (op & 0x0F8000F0U) == 0x00800090U {
    let signed = ((op >> 22) & 1U) != 0U
    let acc = ((op >> 21) & 1U) != 0U
    let s = if ((op >> 20) & 1U) != 0U { "s" } else { "" }
    let rd_hi = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rd_lo = ((op >> 12) & 0xFU).reinterpret_as_int()
    let rs = ((op >> 8) & 0xFU).reinterpret_as_int()
    let rm = (op & 0xFU).reinterpret_as_int()
    let mn = match (signed, acc) {
      (false, false) => "umull"
      (false, true) => "umlal"
      (true, false) => "smull"
      (true, true) => "smlal"
    }
    return "\{mn}\{cond}\{s} \{reg_name(rd_lo)}, \{reg_name(rd_hi)}, \{reg_name(rm)}, \{reg_name(rs)}"
  }
  if (op & 0x0E000090U) == 0x00000090U && ((op >> 5) & 3U) != 0U {
    let load = ((op >> 20) & 1U) != 0U
    let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
    let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
    let sh = (op >> 5) & 3U
    let mn = if !load {
      "strh"
    } else {
      match sh {
        1U => "ldrh"
        2U => "ldrsb"
        _ => "ldrsh"
      }
    }
    let is_imm = ((op >> 22) & 1U) != 0U
    let sign = if ((op >> 23) & 1U) != 0U { "+" } else { "-" }
    if is_imm {
      let imm = (((op >> 8) & 0xFU) << 4) | (op & 0xFU)
      return "\{mn}\{cond} \{reg_name(rd)}, [\{reg_name(rn)}, #\{sign}0x\{hex16(imm)}]"
    } else {
      let rm = (op & 0xFU).reinterpret_as_int()
      return "\{mn}\{cond} \{reg_name(rd)}, [\{reg_name(rn)}, \{sign}\{reg_name(rm)}]"
    }
  }
  if (op & 0x0FBF0FFFU) == 0x010F0000U {
    let psr = if ((op >> 22) & 1U) != 0U { "spsr" } else { "cpsr" }
    let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
    return "mrs\{cond} \{reg_name(rd)}, \{psr}"
  }
  if (op & 0x0FB0FFF0U) == 0x0120F000U || (op & 0x0FB0F000U) == 0x0320F000U {
    let psr = if ((op >> 22) & 1U) != 0U { "spsr" } else { "cpsr" }
    let is_imm = ((op >> 25) & 1U) != 0U
    if is_imm {
      let imm = ror32(
        op & 0xFFU,
        (((op >> 8) & 0xFU) * 2U).reinterpret_as_int(),
      )
      return "msr\{cond} \{psr}, #0x\{hex32(imm)}"
    } else {
      let rm = (op & 0xFU).reinterpret_as_int()
      return "msr\{cond} \{psr}, \{reg_name(rm)}"
    }
  }
  let top = (op >> 25) & 7U
  match top {
    0U | 1U => {
      let opcode = (op >> 21) & 0xFU
      let set_f = ((op >> 20) & 1U) != 0U
      let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
      let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
      let mn = match opcode {
        0U => "and"
        1U => "eor"
        2U => "sub"
        3U => "rsb"
        4U => "add"
        5U => "adc"
        6U => "sbc"
        7U => "rsc"
        8U => "tst"
        9U => "teq"
        10U => "cmp"
        11U => "cmn"
        12U => "orr"
        13U => "mov"
        14U => "bic"
        _ => "mvn"
      }
      let s = if set_f && (opcode < 8U || opcode > 11U) { "s" } else { "" }
      let op2 = if top == 1U {
        let imm = ror32(
          op & 0xFFU,
          (((op >> 8) & 0xFU) * 2U).reinterpret_as_int(),
        )
        "#0x\{hex32(imm)}"
      } else {
        let rm = (op & 0xFU).reinterpret_as_int()
        let st = (op >> 5) & 3U
        if ((op >> 4) & 1U) != 0U {
          let rs = ((op >> 8) & 0xFU).reinterpret_as_int()
          "\{reg_name(rm)}, \{shift_name(st)} \{reg_name(rs)}"
        } else {
          let amt = ((op >> 7) & 0x1FU).reinterpret_as_int()
          if amt == 0 && st == 0U {
            reg_name(rm)
          } else {
            "\{reg_name(rm)}, \{shift_name(st)} #\{amt}"
          }
        }
      }
      if opcode == 13U || opcode == 15U {
        "\{mn}\{cond}\{s} \{reg_name(rd)}, \{op2}"
      } else if opcode >= 8U && opcode <= 11U {
        "\{mn}\{cond} \{reg_name(rn)}, \{op2}"
      } else {
        "\{mn}\{cond}\{s} \{reg_name(rd)}, \{reg_name(rn)}, \{op2}"
      }
    }
    2U | 3U => {
      let load = ((op >> 20) & 1U) != 0U
      let byte_m = ((op >> 22) & 1U) != 0U
      let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
      let rd = ((op >> 12) & 0xFU).reinterpret_as_int()
      let mn = (if load { "ldr" } else { "str" }) +
        (if byte_m { "b" } else { "" })
      let sign = if ((op >> 23) & 1U) != 0U { "+" } else { "-" }
      if top == 2U {
        let imm = op & 0xFFFU
        if imm == 0U {
          "\{mn}\{cond} \{reg_name(rd)}, [\{reg_name(rn)}]"
        } else {
          "\{mn}\{cond} \{reg_name(rd)}, [\{reg_name(rn)}, #\{sign}0x\{hex16(imm)}]"
        }
      } else {
        let rm = (op & 0xFU).reinterpret_as_int()
        "\{mn}\{cond} \{reg_name(rd)}, [\{reg_name(rn)}, \{sign}\{reg_name(rm)}]"
      }
    }
    4U => {
      let load = ((op >> 20) & 1U) != 0U
      let pre = ((op >> 24) & 1U) != 0U
      let up = ((op >> 23) & 1U) != 0U
      let wb = if ((op >> 21) & 1U) != 0U { "!" } else { "" }
      let rn = ((op >> 16) & 0xFU).reinterpret_as_int()
      let mode = match (up, pre) {
        (true, false) => "ia"
        (true, true) => "ib"
        (false, false) => "da"
        (false, true) => "db"
      }
      let mn = if load { "ldm" } else { "stm" }
      let rl = format_rlist(op & 0xFFFFU, "")
      "\{mn}\{cond}\{mode} \{reg_name(rn)}\{wb}, \{rl}"
    }
    5U => {
      let link = ((op >> 24) & 1U) != 0U
      let mut off = op & 0x00FFFFFFU
      if (off & 0x00800000U) != 0U {
        off = off | 0xFF000000U
      }
      let target = pc + 8U + (off << 2)
      let mn = if link { "bl" } else { "b" }
      "\{mn}\{cond} 0x\{hex32(target)}"
    }
    7U =>
      if ((op >> 24) & 1U) != 0U {
        let comment = (op >> 16) & 0xFFU
        "swi\{cond} #0x\{hex16(comment)}"
      } else {
        ".word 0x\{hex32(op)}"
      }
    _ => ".word 0x\{hex32(op)}"
  }
}

///|
/// Disassemble a single 16-bit Thumb instruction at address `pc`.
pub fn disassemble_thumb(op : UInt32, pc : UInt32) -> String {
  let top3 = (op >> 13) & 7U
  match top3 {
    0U => {
      let sub = (op >> 11) & 3U
      if sub == 3U {
        let is_imm = ((op >> 10) & 1U) != 0U
        let is_sub = ((op >> 9) & 1U) != 0U
        let rn_imm = ((op >> 6) & 7U).reinterpret_as_int()
        let rs = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let mn = if is_sub { "sub" } else { "add" }
        if is_imm {
          "\{mn} r\{rd}, r\{rs}, #\{rn_imm}"
        } else {
          "\{mn} r\{rd}, r\{rs}, r\{rn_imm}"
        }
      } else {
        let amt = ((op >> 6) & 0x1FU).reinterpret_as_int()
        let rs = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        "\{shift_name(sub)} r\{rd}, r\{rs}, #\{amt}"
      }
    }
    1U => {
      let kind = (op >> 11) & 3U
      let rd = ((op >> 8) & 7U).reinterpret_as_int()
      let imm = op & 0xFFU
      let mn = match kind {
        0U => "mov"
        1U => "cmp"
        2U => "add"
        _ => "sub"
      }
      "\{mn} r\{rd}, #0x\{hex16(imm)}"
    }
    2U =>
      if ((op >> 10) & 7U) == 0U {
        let alu = (op >> 6) & 0xFU
        let rs = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let mn = match alu {
          0U => "and"
          1U => "eor"
          2U => "lsl"
          3U => "lsr"
          4U => "asr"
          5U => "adc"
          6U => "sbc"
          7U => "ror"
          8U => "tst"
          9U => "neg"
          10U => "cmp"
          11U => "cmn"
          12U => "orr"
          13U => "mul"
          14U => "bic"
          _ => "mvn"
        }
        "\{mn} r\{rd}, r\{rs}"
      } else if ((op >> 10) & 7U) == 1U {
        let kind = (op >> 8) & 3U
        let h1 = ((op >> 7) & 1U).reinterpret_as_int()
        let h2 = ((op >> 6) & 1U).reinterpret_as_int()
        let rs = (h2 << 3) | ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (h1 << 3) | (op & 7U).reinterpret_as_int()
        match kind {
          0U => "add \{reg_name(rd)}, \{reg_name(rs)}"
          1U => "cmp \{reg_name(rd)}, \{reg_name(rs)}"
          2U => "mov \{reg_name(rd)}, \{reg_name(rs)}"
          _ => "bx \{reg_name(rs)}"
        }
      } else if ((op >> 11) & 3U) == 1U {
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let addr = ((pc + 4U) & 0xFFFFFFFCU) + ((op & 0xFFU) << 2)
        "ldr r\{rd}, [pc, #0x\{hex32(addr)}]"
      } else if ((op >> 9) & 1U) == 0U {
        let load = ((op >> 11) & 1U) != 0U
        let byte_m = ((op >> 10) & 1U) != 0U
        let ro = ((op >> 6) & 7U).reinterpret_as_int()
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let mn = (if load { "ldr" } else { "str" }) +
          (if byte_m { "b" } else { "" })
        "\{mn} r\{rd}, [r\{rb}, r\{ro}]"
      } else {
        let h = ((op >> 11) & 1U) != 0U
        let s = ((op >> 10) & 1U) != 0U
        let ro = ((op >> 6) & 7U).reinterpret_as_int()
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let mn = match (s, h) {
          (false, false) => "strh"
          (false, true) => "ldrh"
          (true, false) => "ldsb"
          (true, true) => "ldsh"
        }
        "\{mn} r\{rd}, [r\{rb}, r\{ro}]"
      }
    3U => {
      let byte_m = ((op >> 12) & 1U) != 0U
      let load = ((op >> 11) & 1U) != 0U
      let off5 = (op >> 6) & 0x1FU
      let rb = ((op >> 3) & 7U).reinterpret_as_int()
      let rd = (op & 7U).reinterpret_as_int()
      let mn = (if load { "ldr" } else { "str" }) +
        (if byte_m { "b" } else { "" })
      let off = if byte_m { off5 } else { off5 << 2 }
      "\{mn} r\{rd}, [r\{rb}, #0x\{hex16(off)}]"
    }
    4U =>
      if ((op >> 12) & 1U) == 0U {
        let load = ((op >> 11) & 1U) != 0U
        let off = ((op >> 6) & 0x1FU) << 1
        let rb = ((op >> 3) & 7U).reinterpret_as_int()
        let rd = (op & 7U).reinterpret_as_int()
        let mn = if load { "ldrh" } else { "strh" }
        "\{mn} r\{rd}, [r\{rb}, #0x\{hex16(off)}]"
      } else {
        let load = ((op >> 11) & 1U) != 0U
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let off = (op & 0xFFU) << 2
        let mn = if load { "ldr" } else { "str" }
        "\{mn} r\{rd}, [sp, #0x\{hex16(off)}]"
      }
    5U =>
      if ((op >> 12) & 1U) == 0U {
        let use_sp = ((op >> 11) & 1U) != 0U
        let rd = ((op >> 8) & 7U).reinterpret_as_int()
        let off = (op & 0xFFU) << 2
        let base = if use_sp { "sp" } else { "pc" }
        "add r\{rd}, \{base}, #0x\{hex16(off)}"
      } else if ((op >> 8) & 0xFU) == 0U {
        let neg = ((op >> 7) & 1U) != 0U
        let off = (op & 0x7FU) << 2
        let mn = if neg { "sub" } else { "add" }
        "\{mn} sp, #0x\{hex16(off)}"
      } else {
        let load = ((op >> 11) & 1U) != 0U
        let pc_lr = ((op >> 8) & 1U) != 0U
        let extra = if pc_lr { if load { "pc" } else { "lr" } } else { "" }
        let mn = if load { "pop" } else { "push" }
        "\{mn} \{format_rlist(op & 0xFFU, extra)}"
      }
    6U =>
      if ((op >> 12) & 1U) == 0U {
        let load = ((op >> 11) & 1U) != 0U
        let rb = ((op >> 8) & 7U).reinterpret_as_int()
        let mn = if load { "ldmia" } else { "stmia" }
        let rl = format_rlist(op & 0xFFU, "")
        "\{mn} r\{rb}!, \{rl}"
      } else {
        let cond = (op >> 8) & 0xFU
        if cond == 15U {
          "swi #0x\{hex16(op & 0xFFU)}"
        } else {
          let mut off = op & 0xFFU
          if (off & 0x80U) != 0U {
            off = off | 0xFFFFFF00U
          }
          let target = pc + 4U + (off << 1)
          "b\{cond_suffix(cond)} 0x\{hex32(target)}"
        }
      }
    _ => {
      let sub = (op >> 11) & 3U
      match sub {
        0U => {
          let mut off = op & 0x7FFU
          if (off & 0x400U) != 0U {
            off = off | 0xFFFFF800U
          }
          "b 0x\{hex32(pc + 4U + (off << 1))}"
        }
        2U => "bl.hi #0x\{hex16(op & 0x7FFU)}"
        3U => "bl.lo #0x\{hex16(op & 0x7FFU)}"
        _ => ".hword 0x\{hex16(op)}"
      }
    }
  }
}
