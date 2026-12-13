"""Extrait une image d'un fichier DRS d'Age of Empires (SLP + palette JASC) en PPM.

    python3 -I drs-image.py <fichier.drs> <id slp> <fichier.drs de la palette> <id palette> <sortie.ppm>

Sert à faire les couvertures des jeux à partir des fichiers du jeu du joueur
lui-même (le dépôt ne contient aucune image des jeux). Formats : DRS (archive
d'Ensemble Studios) et SLP 2.0N (images RLE 8 bits), documentés par
openage (github.com/SFTtech/openage, doc/media/).
"""
import struct
import sys


def drs_entries(data):
    ntab = struct.unpack_from("<i", data, 56)[0]
    for i in range(ntab):
        ext, off, n = struct.unpack_from("<4sii", data, 64 + 12 * i)
        for j in range(n):
            fid, foff, fsz = struct.unpack_from("<iii", data, off + 12 * j)
            yield ext[::-1].decode("latin1"), fid, data[foff:foff + fsz]


def drs_get(path, fid, kind):
    data = open(path, "rb").read()
    for ext, i, blob in drs_entries(data):
        if i == fid and ext.strip() == kind:
            return blob
    sys.exit(f"{kind} {fid} introuvable dans {path}")


def palette(blob):
    lines = blob.decode("latin1").split()
    n = int(lines[2])
    return [tuple(int(v) for v in lines[3 + 3 * k:6 + 3 * k]) for k in range(n)]


def decode_slp(d, pal, player=1):
    cmd_off, outline_off, _, _, w, h, _, _ = struct.unpack_from("<iiiiiiii", d, 32)
    img = bytearray(w * h * 3)
    for y in range(h):
        left, right = struct.unpack_from("<HH", d, outline_off + 4 * y)
        if left & 0x8000:
            continue
        p = struct.unpack_from("<I", d, cmd_off + 4 * y)[0]
        x = left

        def put(idx):
            nonlocal x
            if 0 <= x < w:
                r, g, b = pal[idx % len(pal)]
                o = (y * w + x) * 3
                img[o:o + 3] = bytes((r, g, b))
            x += 1

        def count4(c):
            nonlocal p
            n = c >> 4
            if n == 0:
                n = d[p]; p += 1
            return n

        while p < len(d):
            c = d[p]; p += 1
            lo2, lo4 = c & 3, c & 0xF
            if lo4 == 0xF:
                break
            if lo2 == 0:                     # liste de couleurs
                for _ in range(c >> 2):
                    put(d[p]); p += 1
            elif lo2 == 1:                   # saut
                n = c >> 2
                if n == 0:
                    n = d[p]; p += 1
                x += n
            elif lo4 == 2:                   # grande liste
                n = ((c & 0xF0) << 4) + d[p]; p += 1
                for _ in range(n):
                    put(d[p]); p += 1
            elif lo4 == 3:                   # grand saut
                n = ((c & 0xF0) << 4) + d[p]; p += 1
                x += n
            elif lo4 == 6:                   # couleurs du joueur
                for _ in range(count4(c)):
                    put(d[p] + 16 * player); p += 1
            elif lo4 == 7:                   # remplissage
                n = count4(c)
                v = d[p]; p += 1
                for _ in range(n):
                    put(v)
            elif lo4 == 0xA:                 # remplissage couleur du joueur
                n = count4(c)
                v = d[p] + 16 * player; p += 1
                for _ in range(n):
                    put(v)
            elif lo4 == 0xB:                 # ombre
                x += count4(c)
            elif lo4 == 0xE:                 # commandes étendues
                if c in (0x5E, 0x7E):
                    x += d[p]; p += 1
                elif c in (0x4E, 0x6E):
                    x += 1
            else:
                break
    return w, h, img


def main():
    slp_drs, slp_id, pal_drs, pal_id, out = sys.argv[1:6]
    pal = palette(drs_get(pal_drs, int(pal_id), "bina"))
    w, h, img = decode_slp(drs_get(slp_drs, int(slp_id), "slp"), pal)
    with open(out, "wb") as f:
        f.write(b"P6\n%d %d\n255\n" % (w, h))
        f.write(img)


if __name__ == "__main__":
    main()
