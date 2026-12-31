"""2D side-view figure rig and renderer for Ares exercise demonstrations.

Coordinates are in output pixels (W x H, y down). The figure faces right.
Torso angle t: direction hip->shoulder, degrees from vertical-up, + = toward right.
Limb angle a: direction from vertical-down, + = toward right.
"""
import math
from PIL import Image, ImageDraw

W, H = 960, 540
SS = 2  # supersampling
FLOOR = 468

L = dict(torso=118, neck=10, head=21, uarm=64, farm=60, thigh=90, shin=86, foot=26)
LEG = L['thigh'] + L['shin']
ANKLE_H = 9           # ankle height above floor when standing
STAND_HIP_Y = FLOOR - ANKLE_H - LEG * 0.995

# palette
BG_TOP = (243, 244, 246)
BG_BOT = (226, 229, 233)
FLOOR_C = (196, 201, 208)
NEAR = (43, 47, 54)
FAR = (138, 145, 156)
SKIN_HEAD = (43, 47, 54)
ACCENT = (192, 57, 43)
ACCENT_FAR = (214, 138, 128)
STEEL = (70, 78, 90)
STEEL_LIGHT = (120, 128, 140)
BENCH = (150, 158, 170)
BENCH_DARK = (110, 118, 130)
MACHINE = (178, 184, 193)
MAT = (205, 210, 216)
BAND = (200, 64, 50)
CABLE = (90, 98, 110)


def v(a, r):
    """Limb vector for absolute limb angle a (deg from down, + right)."""
    rad = math.radians(a)
    return (r * math.sin(rad), r * math.cos(rad))


def tv(t, r):
    """Torso vector for torso angle t (deg from up, + right)."""
    rad = math.radians(t)
    return (r * math.sin(rad), -r * math.cos(rad))


def add(p, q):
    return (p[0] + q[0], p[1] + q[1])


def sub(p, q):
    return (p[0] - q[0], p[1] - q[1])


def lerp(a, b, e):
    if isinstance(a, tuple):
        return tuple(lerp(x, y, e) for x, y in zip(a, b))
    return a + (b - a) * e


def dist(p, q):
    return math.hypot(p[0] - q[0], p[1] - q[1])


def ik2(root, target, l1, l2, pref):
    """Two-bone IK. Returns (mid, end). pref: direction the middle joint should bulge."""
    dx, dy = target[0] - root[0], target[1] - root[1]
    d = math.hypot(dx, dy)
    d = max(abs(l1 - l2) + 1e-3, min(l1 + l2 - 1e-3, d))
    base = math.atan2(dy, dx)
    c = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
    a = math.acos(max(-1, min(1, c)))
    best = None
    for s in (1, -1):
        ang = base + s * a
        mid = (root[0] + l1 * math.cos(ang), root[1] + l1 * math.sin(ang))
        score = (mid[0] - root[0]) * pref[0] + (mid[1] - root[1]) * pref[1]
        if best is None or score > best[0]:
            best = (score, mid)
    mid = best[1]
    ang2 = math.atan2(target[1] - mid[1], target[0] - mid[0])
    end = (mid[0] + l2 * math.cos(ang2), mid[1] + l2 * math.sin(ang2))
    return mid, end


def limb(root, spec, l1, l2):
    """spec: ('fk', a1, a2) or ('ik', target, pref[, upper_scale]).

    upper_scale < 1 foreshortens the upper segment (e.g. an upper arm pointing
    out to the side, toward the camera, during a shoulder press)."""
    if spec[0] == 'fk':
        mid = add(root, v(spec[1], l1))
        end = add(mid, v(spec[2], l2))
        return mid, end
    scale = spec[3] if len(spec) > 3 else 1.0
    return ik2(root, spec[1], l1 * scale, l2, spec[2])


def body(hip, t, arm_n, arm_f, leg_n, leg_f, head_tilt=0.0, foot_n=90, foot_f=90,
         shoulder_shift=(0, 0)):
    """Builds all joint positions."""
    sh = add(add(hip, tv(t, L['torso'])), shoulder_shift)
    neck = add(sh, tv(t + head_tilt, L['neck']))
    head = add(sh, tv(t + head_tilt, L['neck'] + L['head']))
    j = dict(hip=hip, shoulder=sh, neck=neck, head=head, t=t + head_tilt)
    for side, a, lg, fa in (('n', arm_n, leg_n, foot_n), ('f', arm_f, leg_f, foot_f)):
        j['elbow_' + side], j['wrist_' + side] = limb(sh, a, L['uarm'], L['farm'])
        j['knee_' + side], j['ankle_' + side] = limb(hip, lg, L['thigh'], L['shin'])
        j['toe_' + side] = add(j['ankle_' + side], v(fa, L['foot']))
    return j


def stand_leg(x):
    """Leg IK target for a foot planted on the floor at x (ankle point)."""
    return ('ik', (x, FLOOR - ANKLE_H), (1, 0))


# ---------------------------------------------------------------- drawing

class Canvas:
    def __init__(self):
        self.img = Image.new('RGB', (W * SS, H * SS))
        d = ImageDraw.Draw(self.img)
        for y in range(H * SS):
            k = y / (H * SS - 1)
            d.line([(0, y), (W * SS, y)], fill=tuple(int(BG_TOP[i] + (BG_BOT[i] - BG_TOP[i]) * k) for i in range(3)))
        self.d = d
        # floor
        d.rectangle([0, FLOOR * SS, W * SS, FLOOR * SS + 3 * SS], fill=FLOOR_C)

    def P(self, p):
        return (p[0] * SS, p[1] * SS)

    def capsule(self, a, b, w, color):
        a, b = self.P(a), self.P(b)
        r = w * SS / 2
        self.d.line([a, b], fill=color, width=int(w * SS))
        for p in (a, b):
            self.d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=color)

    def circle(self, c, r, color, outline=None, width=0):
        c = self.P(c)
        r = r * SS
        self.d.ellipse([c[0] - r, c[1] - r, c[0] + r, c[1] + r], fill=color,
                       outline=outline, width=int(width * SS))

    def poly(self, pts, color):
        self.d.polygon([self.P(p) for p in pts], fill=color)

    def line(self, a, b, w, color):
        self.d.line([self.P(a), self.P(b)], fill=color, width=max(1, int(w * SS)))

    def rect(self, x0, y0, x1, y1, color, radius=4):
        self.d.rounded_rectangle([x0 * SS, y0 * SS, x1 * SS, y1 * SS], radius=radius * SS, fill=color)

    def rotated_rect(self, center, length, thick, angle_deg, color):
        """Rectangle centered at center, long axis along angle (deg, screen, 0 = +x)."""
        a = math.radians(angle_deg)
        ux, uy = math.cos(a), math.sin(a)
        nx, ny = -uy, ux
        hl, ht = length / 2, thick / 2
        pts = [(center[0] + ux * hl + nx * ht, center[1] + uy * hl + ny * ht),
               (center[0] - ux * hl + nx * ht, center[1] - uy * hl + ny * ht),
               (center[0] - ux * hl - nx * ht, center[1] - uy * hl - ny * ht),
               (center[0] + ux * hl - nx * ht, center[1] + uy * hl - ny * ht)]
        self.poly(pts, color)

    def image(self):
        return self.img.resize((W, H), Image.LANCZOS)


# ---------------------------------------------------------------- props

def dumbbell(c, p, near=True):
    """A dumbbell seen end-on (plate face) at point p."""
    col = STEEL if near else STEEL_LIGHT
    r = 15
    pts = [(p[0] + r * math.cos(math.radians(30 + 60 * k)), p[1] + r * math.sin(math.radians(30 + 60 * k))) for k in range(6)]
    c.poly(pts, col)
    c.circle(p, 5, (200, 205, 212) if near else (215, 218, 224))


def plate(c, p, r=36, near=True):
    c.circle(p, r, STEEL if near else STEEL_LIGHT)
    c.circle(p, r * 0.55, (95, 103, 116) if near else (160, 166, 176))
    c.circle(p, 5, (205, 210, 216))


def bench(c, x0, x1, top, legs=True):
    c.rect(x0, top, x1, top + 14, BENCH_DARK, 5)
    if legs:
        for x in (x0 + 18, x1 - 24):
            c.rect(x, top + 14, x + 8, FLOOR, BENCH)
        c.rect(x0 + 8, FLOOR - 6, x1 - 8, FLOOR, BENCH)


def mat(c, x0, x1):
    c.rect(x0, FLOOR - 6, x1, FLOOR + 1, MAT, 3)


def band(c, a, b):
    c.line(a, b, 4, BAND)


def cable_tower(c, x, pulley_y, to=None):
    c.rect(x - 14, 60, x + 14, FLOOR, MACHINE, 3)
    c.rect(x - 26, FLOOR - 8, x + 26, FLOOR, BENCH_DARK, 2)
    c.circle((x, pulley_y), 10, STEEL)
    if to is not None:
        c.line((x, pulley_y), to, 2.5, CABLE)


def handle(c, p):
    c.capsule((p[0] - 9, p[1]), (p[0] + 9, p[1]), 6, STEEL)


# ---------------------------------------------------------------- figure

def draw_figure(c, j, hi=(), behind=None, front=None, near_hand=None, far_hand=None):
    """Draws far limbs, torso, head, near limbs. `hi`: segments to highlight."""
    def col(seg, near):
        if seg in hi:
            return ACCENT if near else ACCENT_FAR
        return NEAR if near else FAR

    if behind:
        behind()
    # far side
    c.capsule(j['hip'], j['knee_f'], 23, col('thigh', False))
    c.capsule(j['knee_f'], j['ankle_f'], 19, col('shin', False))
    c.capsule(j['ankle_f'], j['toe_f'], 10, FAR)
    c.capsule(j['shoulder'], j['elbow_f'], 17, col('uarm', False))
    c.capsule(j['elbow_f'], j['wrist_f'], 14, col('farm', False))
    c.circle(j['wrist_f'], 8, FAR)
    if far_hand:
        far_hand()
    # torso (tapered: chest wider)
    hip, sh = j['hip'], j['shoulder']
    tcol = col('torso', True)
    c.capsule(hip, lerp(hip, sh, 0.55), 34, tcol)
    c.capsule(lerp(hip, sh, 0.45), sh, 40, tcol)
    if 'core' in hi:
        c.capsule(lerp(hip, sh, 0.12), lerp(hip, sh, 0.6), 22, ACCENT)
    front_v = (math.cos(math.radians(_torso_t(j))), math.sin(math.radians(_torso_t(j))))
    if 'chest' in hi:
        c.capsule(add(lerp(hip, sh, 0.58), (front_v[0] * 9, front_v[1] * 9)),
                  add(lerp(hip, sh, 0.88), (front_v[0] * 9, front_v[1] * 9)), 20, ACCENT)
    if 'back' in hi:
        c.capsule(add(lerp(hip, sh, 0.40), (-front_v[0] * 9, -front_v[1] * 9)),
                  add(lerp(hip, sh, 0.86), (-front_v[0] * 9, -front_v[1] * 9)), 20, ACCENT)
    c.capsule(sh, j['neck'], 14, tcol)
    c.circle(j['head'], L['head'], SKIN_HEAD)
    # near side
    c.capsule(j['hip'], j['knee_n'], 25, col('thigh', True))
    if 'glute' in hi:
        c.circle(j['hip'], 17, ACCENT)
    c.capsule(j['knee_n'], j['ankle_n'], 20, col('shin', True))
    c.capsule(j['ankle_n'], j['toe_n'], 11, NEAR)
    c.capsule(j['shoulder'], j['elbow_n'], 18, col('uarm', True))
    if 'delt' in hi:
        c.circle(j['shoulder'], 13, ACCENT)
    c.capsule(j['elbow_n'], j['wrist_n'], 15, col('farm', True))
    c.circle(j['wrist_n'], 8.5, NEAR)
    if near_hand:
        near_hand()
    if front:
        front()


def _torso_t(j):
    dx, dy = j['shoulder'][0] - j['hip'][0], j['shoulder'][1] - j['hip'][1]
    return math.degrees(math.atan2(dx, -dy))


def ease(p, hold=0.08):
    """0 -> 1 -> 0 over one rep with short holds at both ends."""
    e = 0.5 - 0.5 * math.cos(2 * math.pi * p)
    return max(0.0, min(1.0, (e - hold) / (1 - 2 * hold)))
