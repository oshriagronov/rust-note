from pathlib import Path
import random
import sys
import zlib

path = Path(sys.argv[1])
page_count = int(sys.argv[2])
width, height = 850, 1100
objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b""]
pages = []

def stream(data, options=b""):
    return b"<< /Length %d %s >>\nstream\n" % (len(data), options) + data + b"\nendstream"

for page in range(page_count):
    rng = random.Random(page)
    row = bytearray(width * height)
    noise = rng.randbytes(len(row))
    row[:] = bytes(235 + (n % 19) for n in noise)
    rows = [90, *range(165, 950, 24)]
    for y in rows:
        x = 72
        while x < 750:
            end = min(x + rng.randrange(9, 53), 750)
            for yy in range(y, y + 3):
                offset = yy * width
                row[offset + x:offset + end] = bytes([rng.randrange(45, 110)]) * (end - x)
            x = end + rng.randrange(4, 16)
    image_id = len(objects) + 1
    contents_id = image_id + 1
    page_id = contents_id + 1
    objects.append(stream(zlib.compress(row, level=3),
        b"/Type /XObject /Subtype /Image /Width 850 /Height 1100 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode"))
    objects.append(stream(b"q 612 0 0 792 0 0 cm /Scan Do Q"))
    objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Scan {image_id} 0 R >> >> /Contents {contents_id} 0 R >>".encode())
    pages.append(f"{page_id} 0 R")
objects[1] = f"<< /Type /Pages /Count {len(pages)} /Kids [{' '.join(pages)}] >>".encode()
with path.open("wb") as pdf:
    pdf.write(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, value in enumerate(objects, 1):
        offsets.append(pdf.tell())
        pdf.write(f"{number} 0 obj\n".encode() + value + b"\nendobj\n")
    xref = pdf.tell()
    pdf.write(f"xref\n0 {len(offsets) + 1}\n0000000000 65535 f \n".encode())
    for offset in offsets:
        pdf.write(f"{offset:010d} 00000 n \n".encode())
    pdf.write(f"trailer\n<< /Size {len(offsets) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
