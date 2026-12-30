#!/usr/bin/env python3
"""Assembler for the PE-1 protocol-emulation core (see docs/isa.md).

Usage:  pe_asm.py prog.asm [-o prog.hex] [-l]      (-l prints a listing)
API:    from pe_asm import assemble;  words = assemble(text)
"""
import re
import sys

AW = 6  # program address bits (64 words per core)

OPS = dict(jmp=0, wait=1, delay=2, set=3, out=4, in_=5, pp=6, mov=7, alu=8, ldi=9, irq=10, halt=11)
JMP_COND = {"": 0, "always": 0, "x--": 1, "y--": 2, "x==y": 3, "pin": 4, "!pin": 5, "!osre": 6, "x<y": 7}
SET_DEST = {"pins": 0, "pindirs": 1, "x": 2, "y": 3}
OUT_DEST = {"pins": 0, "pindirs": 1, "x": 2, "y": 3, "null": 4, "pc": 5, "isr": 6}
IN_SRC = {"pins": 0, "x": 1, "y": 2, "null": 3, "osr": 4}
MOV_DEST = {"pins": 0, "x": 1, "y": 2, "isr": 3, "osr": 4, "pc": 5}
MOV_SRC = {"pins": 0, "x": 1, "y": 2, "null": 3, "isr": 4, "osr": 5, "status": 6}
ALU_OP = {"add": 0, "sub": 1, "and": 2, "or": 3, "xor": 4, "shl": 5, "shr": 6, "not": 7}


class AsmError(Exception):
    pass


def enc(op, dly, opr):
    assert 0 <= dly < 4 and 0 <= opr < 1024
    return (op << 12) | (dly << 10) | opr


def num(tok, symbols):
    tok = tok.strip()
    if tok in symbols:
        return symbols[tok]
    try:
        return int(tok, 0)
    except ValueError:
        raise AsmError(f"bad number or unknown symbol: {tok!r}")


def strip(line):
    line = re.split(r"[;#]|//", line)[0]
    return line.strip()


def parse_line(line):
    """-> (labels, mnemonic, args list, delay)"""
    labels = []
    while True:
        m = re.match(r"^([A-Za-z_][\w]*):\s*(.*)$", line)
        if not m:
            break
        labels.append(m.group(1))
        line = m.group(2)
    if not line:
        return labels, None, [], 0
    dly = 0
    m = re.search(r"\[(\d+)\]\s*$", line)
    if m:
        dly = int(m.group(1))
        line = line[: m.start()].strip()
    parts = line.split(None, 1)
    mn = parts[0].lower()
    args = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
    return labels, mn, args, dly


def assemble(text, listing=False, defines=None):
    """defines: optional {name: int} that override the program's own `.define` lines (like -D on a C compiler)."""
    defines = dict(defines or {})
    symbols = dict(defines)
    items = []  # (lineno, mnemonic, args, dly, addr)
    addr = 0
    lines = text.splitlines()
    # pass 1: labels, defines
    for ln, raw in enumerate(lines, 1):
        line = strip(raw)
        if not line:
            continue
        if line.lower().startswith(".define"):
            _, name, val = line.split(None, 2)
            if name not in defines:
                symbols[name] = int(val, 0)
            continue
        if line.lower().startswith(".org"):
            addr = int(line.split()[1], 0)
            continue
        labels, mn, args, dly = parse_line(line)
        for l in labels:
            if l in symbols:
                raise AsmError(f"line {ln}: duplicate label {l}")
            symbols[l] = addr
        if mn is None:
            continue
        items.append((ln, mn, args, dly, addr))
        addr += 1
    if addr > (1 << AW):
        raise AsmError(f"program too long: {addr} words > {1 << AW}")

    words = {}
    lst = []
    for ln, mn, args, dly, a in items:
        try:
            w = encode(mn, args, dly, symbols)
        except AsmError as e:
            raise AsmError(f"line {ln}: {e}")
        words[a] = w
        lst.append(f"{a:02x}: {w:04x}  {mn} {', '.join(args)}" + (f" [{dly}]" if dly else ""))
    n = max(words) + 1 if words else 0
    out = [words.get(i, enc(OPS["mov"], 0, (2 << 7) | (2 << 2))) for i in range(n)]  # fill holes with NOP (mov y,y)
    return (out, "\n".join(lst)) if listing else out


def need(args, n, mn):
    if len(args) != n:
        raise AsmError(f"{mn} takes {n} operand(s), got {len(args)}")


def encode(mn, args, dly, sym):
    if mn == "nop":
        return enc(OPS["mov"], dly, (2 << 7) | (2 << 2))  # mov y, y
    if mn == "jmp":
        if len(args) == 1:
            cond, target = "", args[0]
        else:
            need(args, 2, mn)
            cond, target = args[0].lower().replace(" ", ""), args[1]
        if cond not in JMP_COND:
            raise AsmError(f"unknown jmp condition {cond!r}")
        t = num(target, sym)
        if not 0 <= t < (1 << AW):
            raise AsmError("jump target out of range")
        return enc(OPS["jmp"], dly, (JMP_COND[cond] << 7) | t)
    if mn == "wait":
        if len(args) == 1:           # allow "wait 0 pin 5" as well as "wait 0, pin, 5"
            args = args[0].split()
        need(args, 3, mn)
        pol = num(args[0], sym)
        kind = args[1].lower()
        idx = num(args[2], sym)
        if kind == "pin":
            if idx > 15: raise AsmError("pin index 0..15")
            return enc(OPS["wait"], dly, ((pol & 1) << 8) | idx)
        if kind == "irq":
            if idx > 3: raise AsmError("irq index 0..3")
            return enc(OPS["wait"], dly, (1 << 9) | ((pol & 1) << 8) | idx)
        raise AsmError("wait <0|1> pin|irq N")
    if mn == "delay":
        need(args, 1, mn)
        n = num(args[0], sym)
        if not 0 <= n < 1024: raise AsmError("delay 0..1023")
        return enc(OPS["delay"], 0, n)
    if mn == "set":
        need(args, 2, mn)
        d = args[0].lower()
        if d not in SET_DEST: raise AsmError(f"bad set dest {d}")
        v = num(args[1], sym)
        if not 0 <= v < 256: raise AsmError("set value 0..255")
        return enc(OPS["set"], dly, (SET_DEST[d] << 8) | v)
    if mn == "out":
        need(args, 2, mn)
        d = args[0].lower()
        if d not in OUT_DEST: raise AsmError(f"bad out dest {d}")
        c = num(args[1], sym)
        if not 1 <= c <= 8: raise AsmError("bit count 1..8")
        return enc(OPS["out"], dly, (OUT_DEST[d] << 7) | (c & 0xF))
    if mn == "in":
        need(args, 2, mn)
        s = args[0].lower()
        if s not in IN_SRC: raise AsmError(f"bad in src {s}")
        c = num(args[1], sym)
        if not 1 <= c <= 8: raise AsmError("bit count 1..8")
        return enc(OPS["in_"], dly, (IN_SRC[s] << 7) | (c & 0xF))
    if mn in ("push", "pull"):
        blk = 1 if (args and args[0].lower() == "block") else 0
        return enc(OPS["pp"], dly, ((1 if mn == "pull" else 0) << 9) | (blk << 8))
    if mn == "mov":
        need(args, 2, mn)
        d = args[0].lower()
        s = args[1].lower().replace(" ", "")
        mod = 0
        if s.startswith("!") or s.startswith("~"):
            mod, s = 1, s[1:]
        elif s.startswith("::"):
            mod, s = 2, s[2:]
        if d not in MOV_DEST or s not in MOV_SRC: raise AsmError("bad mov operands")
        return enc(OPS["mov"], dly, (MOV_DEST[d] << 7) | (mod << 5) | (MOV_SRC[s] << 2))
    if mn in ALU_OP:
        dest = args[0].lower()
        if dest not in ("x", "y"): raise AsmError("alu dest must be x or y")
        dy = 1 if dest == "y" else 0
        op = ALU_OP[mn]
        if mn in ("shl", "shr", "not"):
            need(args, 1, mn)
            return enc(OPS["alu"], dly, (dy << 9) | (op << 6))
        need(args, 2, mn)
        s = args[1].lower()
        if s in ("x", "y"):
            if s == dest: raise AsmError("alu src must differ from dest")
            return enc(OPS["alu"], dly, (dy << 9) | (op << 6))
        v = num(args[1], sym)
        if not 0 <= v < 32: raise AsmError("alu immediate 0..31")
        return enc(OPS["alu"], dly, (dy << 9) | (op << 6) | (1 << 5) | v)
    if mn == "ldi":
        need(args, 2, mn)
        d = args[0].lower()
        if d not in ("osr", "isr"): raise AsmError("ldi osr|isr, imm")
        v = num(args[1], sym)
        if not 0 <= v < 256: raise AsmError("ldi value 0..255")
        return enc(OPS["ldi"], dly, ((0 if d == "osr" else 1) << 8) | v)
    if mn == "irq":
        need(args, 2, mn)
        m = args[0].lower()
        if m not in ("set", "clear"): raise AsmError("irq set|clear N")
        i = num(args[1], sym)
        if i > 3: raise AsmError("irq index 0..3")
        return enc(OPS["irq"], dly, ((1 if m == "clear" else 0) << 8) | i)
    if mn == "halt":
        return enc(OPS["halt"], dly, 0)
    raise AsmError(f"unknown mnemonic {mn!r}")


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("-o", "--out")
    ap.add_argument("-l", "--listing", action="store_true")
    a = ap.parse_args()
    words, lst = assemble(open(a.src).read(), listing=True)
    if a.listing:
        print(lst)
    txt = "\n".join(f"{w:04x}" for w in words) + "\n"
    if a.out:
        open(a.out, "w").write(txt)
    elif not a.listing:
        sys.stdout.write(txt)
