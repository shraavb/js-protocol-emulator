"""Assembler defines for the SPI examples: pick a mode (0..3 = CPOL<<1 | CPHA) without editing the .asm files."""


def master_defines(mode, half=4):
    cpol, cpha = mode >> 1, mode & 1
    return {"CPOL": cpol, "P1": cpol ^ cpha, "P2": cpol ^ cpha ^ 1, "IDLEP": 2 | cpol, "H": half}


def slave_file(mode):
    return "spi_slave_cpha1.asm" if mode & 1 else "spi_slave_cpha0.asm"


def slave_defines(mode, sck=3, mosi_cs=5):
    cpol = mode >> 1
    return {"ACT": cpol ^ 1, "IDL": cpol, "SCK": sck, "CS": mosi_cs}
