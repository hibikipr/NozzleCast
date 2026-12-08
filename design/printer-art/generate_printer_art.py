#!/usr/bin/env python3
"""Draws the three non-Bambu printer illustrations (generic, CoreXY, cartesian) as 640x640 PNGs.

Original artwork in the same flat style and on the same 640x640 layout as the Bambu `Printer*`
assets, so `PrinterArtGeometry` (AnimatedPrinterImage.swift) can animate them: the head sits at
(295,258,36x46), the rail at y 275, the chamber window spans x 119-520, the status light is the
bar on the right and the display pill sits top left.

    python3 generate_printer_art.py <output-dir>
"""
import sys
from PIL import Image, ImageDraw

S = 4  # supersampling
N = 640


def hexc(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


class Canvas:
    def __init__(self):
        self.im = Image.new('RGBA', (N * S, N * S), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.im)

    def rr(self, box, r, fill, outline=None, width=0):
        x0, y0, x1, y1 = [v * S for v in box]
        self.d.rounded_rectangle((x0, y0, x1 - 1, y1 - 1), r * S, fill=hexc(fill) if fill else None,
                                 outline=hexc(outline) if outline else None, width=width * S)

    def ell(self, box, fill):
        x0, y0, x1, y1 = [v * S for v in box]
        self.d.ellipse((x0, y0, x1 - 1, y1 - 1), fill=hexc(fill))

    def clip(self, box, r):
        """Cut everything outside a rounded rectangle, so square-edged fills can't leak past a corner."""
        mask = Image.new('L', self.im.size, 0)
        x0, y0, x1, y1 = [v * S for v in box]
        ImageDraw.Draw(mask).rounded_rectangle((x0, y0, x1 - 1, y1 - 1), r * S, fill=255)
        self.im.putalpha(Image.composite(self.im.getchannel('A'), Image.new('L', self.im.size, 0), mask))
        self.d = ImageDraw.Draw(self.im)

    def save(self, path):
        self.im.resize((N, N), Image.LANCZOS).save(path, optimize=True)


def feet(c, color):
    c.rr((102, 528, 170, 540), 5, color)
    c.rr((470, 528, 538, 540), 5, color)


def head(c, hx=295, hy=258):
    c.rr((hx, hy, hx + 36, hy + 46), 7, '#2D5DBE')
    c.rr((hx + 5, hy + 5, hx + 31, hy + 11), 3, '#5C84D6')


def side_light(c):
    c.rr((539, 213, 549, 351), 5, '#5C84D6')


def display(c, body, edge):
    c.rr((107, 123, 197, 162), 10, body, edge, 2)
    c.rr((111, 127, 193, 138), 4, '#2B5DC5')


def generic(c):
    # Neutral enclosed printer, in warm sand with a warm dark chamber so it can't be mistaken for a
    # silver Bambu model; no model-specific details.
    c.rr((62, 92, 578, 545), 48, '#E3D9C6', '#A39579', 3)
    c.rr((90, 115, 550, 168), 26, '#CFC3AB')
    display(c, '#3A3F49', '#2A2E36')
    c.rr((119, 190, 520, 490), 26, '#4A4640')
    c.rr((138, 275, 501, 287), 6, '#968D7E')
    head(c)
    c.rr((486, 270, 494, 330), 4, '#D8CDB8')  # door handle
    side_light(c)
    feet(c, '#AFA38B')


def corexy(c):
    # Dark enclosed cube: slim corner posts, vented top panel, grey glass.
    c.rr((62, 92, 578, 545), 22, '#343841', '#1F2229', 3)
    c.rr((90, 112, 550, 168), 12, '#262930')
    for i in range(9):  # vent slots in the top panel
        c.rr((330 + i * 22, 130, 342 + i * 22, 150), 4, '#14161B')
    display(c, '#14181F', '#0C0E12')
    c.rr((119, 190, 520, 490), 8, '#3B424E', '#59616F', 3)
    for x in (112, 514):  # corner posts
        c.rr((x, 184, x + 14, 496), 4, '#4A515D')
    c.rr((138, 275, 501, 287), 6, '#7A8392')
    head(c)
    c.rr((486, 270, 494, 330), 4, '#B5BCC7')
    c.rr((130, 476, 510, 484), 3, '#59616F')  # build plate edge
    side_light(c)
    feet(c, '#6B7280')


def cartesian(c):
    # Open-frame bed-slinger: two uprights, a top beam with the display, the gantry rail across
    # an open (flat, light) interior, and a heated bed on the base slab.
    c.rr((62, 92, 578, 545), 40, '#E9EBEF')                    # open interior, behind the head
    c.rr((62, 92, 578, 168), 40, '#CDD1D8')                    # top beam
    c.rr((62, 130, 578, 168), 0, '#CDD1D8')
    c.rr((62, 168, 112, 545), 0, '#C4C9D1')                    # left upright
    c.rr((528, 168, 578, 545), 0, '#C4C9D1')                   # right upright
    c.rr((62, 492, 578, 545), 40, '#C4C9D1')                   # base slab
    c.rr((62, 492, 578, 510), 0, '#C4C9D1')
    c.rr((112, 168, 528, 492), 0, '#E9EBEF')
    for x in (112, 520):                                       # inner edges of the uprights
        c.rr((x, 168, x + 8, 492), 0, '#B3B9C3')
    display(c, '#3A3F49', '#2A2E36')
    c.rr((138, 275, 501, 287), 6, '#979EA8')                   # gantry rail
    head(c)
    c.rr((130, 478, 510, 498), 6, '#5A606B')                   # heated bed
    c.rr((146, 478, 494, 486), 3, '#2F343C')                   # print sheet
    c.clip((62, 92, 578, 545), 40)
    c.rr((62, 92, 578, 545), 40, None, '#8A909C', 3)           # one outline round it all
    c.rr((541, 213, 549, 351), 4, '#5C84D6')                   # status light on the right upright
    feet(c, '#9AA1AD')


if __name__ == '__main__':
    out = sys.argv[1]
    for name, fn in (('printergeneric', generic), ('printercorexy', corexy), ('printercartesian', cartesian)):
        c = Canvas()
        fn(c)
        c.save(f'{out}/{name}.png')
