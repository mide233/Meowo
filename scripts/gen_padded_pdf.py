#!/usr/bin/env python3
"""Writes a small valid two-page vector PDF padded to a target size.

The padding is a PDF comment placed between the header and the first object;
offsets are tracked while streaming so the generator uses constant memory.
"""
import sys
from pathlib import Path


def build(path: Path, padding_bytes: int) -> None:
    content1 = (
        "BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n"
        "0 0 1 rg 20 20 260 100 re f\n"
        "1 0 0 RG 3 w 20 200 m 280 300 l S\n"
    )
    content2 = (
        "BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n"
        "0 .6 .2 rg 100 100 100 100 re f\n"
    )
    objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
        f"<< /Length {len(content1)} >>\nstream\n{content1}endstream",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
        "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
        f"<< /Length {len(content2)} >>\nstream\n{content2}endstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    with path.open("wb") as out:
        offset = 0

        def write(data: bytes) -> None:
            nonlocal offset
            out.write(data)
            offset += len(data)

        write(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
        if padding_bytes > 0:
            remaining = padding_bytes
            write(b"%")
            chunk = b"x" * (1024 * 1024)
            while remaining > 0:
                take = min(remaining, len(chunk))
                write(chunk[:take])
                remaining -= take
            write(b"\n")
        offsets = []
        for index, obj in enumerate(objects, start=1):
            offsets.append(offset)
            write(f"{index} 0 obj\n{obj}\nendobj\n".encode("latin-1"))
        xref = offset
        write(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode("ascii"))
        for item in offsets:
            write(f"{item:010d} 00000 n \n".encode("ascii"))
        write(
            (
                f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
                f"startxref\n{xref}\n%%EOF\n"
            ).encode("ascii")
        )


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: gen_padded_pdf.py <output.pdf> <padding-bytes>")
    build(Path(sys.argv[1]), int(sys.argv[2]))
