"""Pose definitions for every Ares library exercise.

Each exercise is a function scene(p, c) that draws one frame for rep phase p in [0, 1).
"""
import math
from rig import *

CX = 480


def t_from(hip, shoulder):
    dx, dy = shoulder[0] - hip[0], shoulder[1] - hip[1]
    return math.degrees(math.atan2(dx, -dy))


def solve(f, lo, hi, target, n=40):
    """Bisection: find x in [lo, hi] with f(x) == target (f monotonic)."""
    flo = f(lo) - target
    for _ in range(n):
        mid = (lo + hi) / 2
        fm = f(mid) - target
        if (fm < 0) == (flo < 0):
            lo, flo = mid, fm
        else:
            hi = mid
    return (lo + hi) / 2


def stand_hip(ax, dx=-5, drop=0.0):
    return (ax + dx, STAND_HIP_Y + drop)


# ======================================================================= push-ups

def pushup_scene(kind='standard'):
    """kind: standard, knee, incline, decline, close, (pike handled separately)."""
    hand_y = FLOOR - 8
    box_top = None
    if kind == 'incline':
        box_top = FLOOR - 92
        hand_y = box_top - 8
    pivot_len = LEG + L['torso']
    if kind == 'knee':
        pivot = (300, FLOOR - 13)
        pivot_len = L['thigh'] + L['torso']
    elif kind == 'decline':
        pivot = (180, FLOOR - 84)   # ankle on a bench
    else:
        pivot = (200, FLOOR - 24)

    arm = L['uarm'] + L['farm']

    def shoulder_at(phi):
        return (pivot[0] + pivot_len * math.cos(math.radians(phi)),
                pivot[1] - pivot_len * math.sin(math.radians(phi)))

    top_phi = solve(lambda ph: hand_y - shoulder_at(ph)[1], -20, 60, arm * 0.96)
    bot_phi = solve(lambda ph: hand_y - shoulder_at(ph)[1], -20, 60, arm * 0.42)
    hand = (shoulder_at(top_phi)[0] + 4, hand_y)
    pref = (-1, -0.35) if kind != 'close' else (-1, 0.05)

    def scene(p, c):
        e = ease(p)
        phi = lerp(top_phi, bot_phi, e)
        r = math.radians(phi)
        if kind == 'knee':
            hip = (pivot[0] + L['thigh'] * math.cos(r), pivot[1] - L['thigh'] * math.sin(r))
            legs = ('fk', phi - 90, -102)
            foot = -20
        else:
            hip = (pivot[0] + LEG * math.cos(r), pivot[1] - LEG * math.sin(r))
            legs = ('fk', phi - 90, phi - 90)
            foot = phi - 18 if kind != 'decline' else phi - 25
        t = 90 - phi
        j = body(hip, t, ('ik', hand, pref), ('ik', (hand[0] - 3, hand[1]), pref), legs, legs,
                 head_tilt=-4, foot_n=foot, foot_f=foot)

        def behind():
            if kind in ('standard', 'close', 'knee'):
                mat(c, 150, 720)
            if box_top is not None:
                c.rect(hand[0] - 70, box_top, hand[0] + 60, FLOOR, BENCH_DARK, 6)
            if kind == 'decline':
                bench(c, 80, 260, FLOOR - 76)
        hi = ('uarm', 'farm') if kind == 'close' else ('chest', 'uarm')
        draw_figure(c, j, hi=hi, behind=behind)
    return scene


def pike_pushup(p, c):
    hand = (560, FLOOR - 8)
    ankle = (262, FLOOR - 20)
    e = ease(p)
    hip = lerp((420, FLOOR - 215), (440, FLOOR - 205), e)
    # shoulder travels down toward the hands
    sh_target = lerp((538, FLOOR - 128), (548, FLOOR - 58), e)
    t = t_from(hip, sh_target)
    j = body(hip, t, ('ik', hand, (-0.2, -1)), ('ik', (hand[0] - 3, hand[1]), (-0.2, -1)),
             ('ik', ankle, (-1, 0.3)), ('ik', ankle, (-1, 0.3)), head_tilt=8, foot_n=60, foot_f=60)
    draw_figure(c, j, hi=('delt', 'uarm'), behind=lambda: mat(c, 250, 700))


# ======================================================================= bench / chest press

BENCH_TOP = FLOOR - 104


def supine_on(hip, head_left=True):
    return -90


def bench_press(weight='dumbbell'):
    def scene(p, c):
        e = ease(p)
        floor = weight == 'floor'
        top_y = FLOOR - 18 if floor else BENCH_TOP - 16
        hip = (470, top_y)
        sh = (hip[0] - L['torso'], hip[1])
        hi_w = (sh[0] + 6, sh[1] - 118)
        lo_w = (sh[0] + 14, sh[1] - (52 if floor else 24))
        w = lerp(hi_w, lo_w, e)
        pref = (0.55, 1) if floor else (0.25, 1)
        ankle = (548, FLOOR - 9)
        legs = ('ik', ankle, (1, -1))
        if floor:
            legs = ('ik', (585, FLOOR - 9), (0.2, -1))
        j = body(hip, -90, ('ik', w, pref), ('ik', (w[0] - 4, w[1]), pref), legs, legs, head_tilt=0)

        def behind():
            if floor:
                mat(c, 220, 700)
            else:
                bench(c, 250, 560, BENCH_TOP)

        def near_hand():
            if weight in ('dumbbell', 'floor'):
                dumbbell(c, j['wrist_n'])
            elif weight == 'band':
                pass

        def far_hand():
            if weight in ('dumbbell', 'floor'):
                dumbbell(c, j['wrist_f'], near=False)

        def front():
            if weight == 'barbell':
                plate(c, j['wrist_n'])
        draw_figure(c, j, hi=('chest', 'uarm'), behind=behind, near_hand=near_hand,
                    far_hand=far_hand, front=front)
    return scene


def seat(c, hip, height=None):
    top = hip[1] + 16 if height is None else height
    c.rect(hip[0] - 50, top, hip[0] + 40, top + 14, BENCH_DARK, 5)
    c.rect(hip[0] - 10, top + 14, hip[0] + 2, FLOOR, BENCH)
    c.rect(hip[0] - 45, FLOOR - 6, hip[0] + 40, FLOOR, BENCH)


def back_pad(c, hip, t):
    """Seat back behind a seated torso leaning t degrees."""
    a = math.radians(t)
    behind = (-math.cos(a) * 22, -math.sin(a) * 22)   # perpendicular, toward the back
    start = add(hip, behind)
    end = add(start, tv(t, 150))
    c.capsule(start, end, 16, BENCH_DARK)


def chest_press_machine(p, c):
    e = ease(p)
    hip = (420, FLOOR - 138)
    t = -6
    sh = add(hip, tv(t, L['torso']))
    w = lerp((sh[0] + 36, sh[1] + 16), (sh[0] + 116, sh[1] + 10), e)
    legs = ('ik', (520, FLOOR - 9), (1, -0.2))
    j = body(hip, t, ('ik', w, (-1, 0.6), lerp(0.7, 1.0, e)), ('ik', (w[0] - 3, w[1]), (-1, 0.6), lerp(0.7, 1.0, e)), legs, legs)
    pivot = (352, sh[1] - 20)

    def behind():
        c.rect(340, 70, 362, FLOOR, MACHINE, 3)
        c.rect(300, FLOOR - 8, 400, FLOOR, BENCH_DARK, 2)
        seat(c, hip, height=hip[1] + 18)
        back_pad(c, hip, t)
        c.capsule(pivot, j['wrist_f'], 9, STEEL_LIGHT)

    def front():
        c.capsule(pivot, j['wrist_n'], 10, STEEL)
        c.circle(pivot, 9, STEEL)
        c.capsule((j['wrist_n'][0], j['wrist_n'][1] - 12), (j['wrist_n'][0], j['wrist_n'][1] + 12), 9, STEEL)
    draw_figure(c, j, hi=('chest', 'uarm'), behind=behind, front=front)


def band_chest_press(p, c):
    e = ease(p)
    ax = 470
    hip = stand_hip(ax)
    t = 6
    sh = add(hip, tv(t, L['torso']))
    w = lerp((sh[0] + 30, sh[1] + 18), (sh[0] + 120, sh[1] + 8), e)
    j = body(hip, t, ('ik', w, (0, 1)), ('ik', (w[0] - 3, w[1]), (0, 1)), stand_leg(ax + 30), stand_leg(ax - 30))
    anchor = (250, sh[1] + 10)

    def behind():
        c.rect(236, 40, 250, FLOOR, MACHINE, 2)
        band(c, anchor, j['wrist_f'])

    def front():
        band(c, anchor, j['wrist_n'])
        handle(c, j['wrist_n'])
    draw_figure(c, j, hi=('chest', 'uarm'), behind=behind, front=front)


# ======================================================================= overhead press

def overhead_press(weight='dumbbell'):
    def scene(p, c):
        e = ease(p)
        ax = 470
        hip = stand_hip(ax)
        t = -2
        sh = add(hip, tv(t, L['torso']))
        # The upper arm points out to the side at the bottom (toward the camera),
        # so it is foreshortened, then lengthens as the arm rises.
        if weight == 'barbell':
            lo, scale = (sh[0] + 26, sh[1] - 8), lerp(0.62, 1.0, e)
            pref = (1, 0.6)
        else:
            lo, scale = (sh[0] + 8, sh[1] - 30), lerp(0.42, 1.0, e)
            pref = (0.5, 1)
        hi_ = (sh[0] + 4, sh[1] - 120)
        w = lerp(lo, hi_, e)
        j = body(hip, t, ('ik', w, pref, scale), ('ik', (w[0] - 3, w[1]), pref, scale),
                 stand_leg(ax + 8), stand_leg(ax - 8))

        def behind():
            if weight == 'band':
                band(c, (ax - 2, FLOOR - 4), j['wrist_f'])

        def far_hand():
            if weight == 'dumbbell':
                dumbbell(c, j['wrist_f'], near=False)

        def near_hand():
            if weight == 'dumbbell':
                dumbbell(c, j['wrist_n'])

        def front():
            if weight == 'barbell':
                plate(c, j['wrist_n'], r=34)
            if weight == 'band':
                band(c, (ax + 6, FLOOR - 4), j['wrist_n'])
        draw_figure(c, j, hi=('delt', 'uarm'), behind=behind, far_hand=far_hand,
                    near_hand=near_hand, front=front)
    return scene


# ======================================================================= squats / legs

def squat(kind='bodyweight'):
    def scene(p, c):
        e = ease(p)
        ax = 488
        top = stand_hip(ax, dx=-8)
        bottom = (ax - 92, FLOOR - ANKLE_H - 108)
        if kind == 'band':
            bottom = (ax - 84, FLOOR - ANKLE_H - 116)
        hip = lerp(top, bottom, e)
        t = lerp(4, 42 if kind != 'goblet' else 30, e)
        sh = add(hip, tv(t, L['torso']))
        legs_n, legs_f = stand_leg(ax), stand_leg(ax - 6)
        if kind == 'bodyweight':
            a1 = lerp(10, 88, e)
            arms_n = ('fk', a1, a1 + 2)
            arms_f = ('fk', a1 - 3, a1)
        elif kind == 'goblet':
            w = add(sh, (30, 32))
            arms_n = ('ik', w, (0.2, 1))
            arms_f = ('ik', (w[0] - 4, w[1]), (0.2, 1))
        elif kind == 'barbell':
            w = add(sh, (-6, -2))
            arms_n = ('ik', w, (-0.2, 1))
            arms_f = ('ik', (w[0] - 3, w[1]), (-0.2, 1))
        else:  # band
            w = add(sh, (16, 4))
            arms_n = ('ik', w, (0.1, 1))
            arms_f = ('ik', (w[0] - 3, w[1]), (0.1, 1))
        j = body(hip, t, arms_n, arms_f, legs_n, legs_f, head_tilt=-t * 0.35)

        def near_hand():
            if kind == 'goblet':
                dumbbell(c, (j['wrist_n'][0] + 4, j['wrist_n'][1] - 6))

        def behind():
            if kind == 'band':
                band(c, (ax + 4, FLOOR - 4), j['wrist_f'])

        def front():
            if kind == 'barbell':
                plate(c, add(j['shoulder'], tv(t, 4)), r=38)
            if kind == 'band':
                band(c, (ax + 10, FLOOR - 4), j['wrist_n'])
        draw_figure(c, j, hi=('thigh', 'glute'), near_hand=near_hand, behind=behind, front=front)
    return scene


def lunge(weighted=False):
    def scene(p, c):
        front_x = 530
        start_x = 478
        back_x = 330
        # 0-.2 step back, .2-.5 lower, .5-.8 rise, .8-1 step in
        if p < 0.2:
            k = p / 0.2
            k = 0.5 - 0.5 * math.cos(math.pi * k)
            rear = (lerp(start_x, back_x, k), FLOOR - ANKLE_H - 26 * math.sin(math.pi * k) - lerp(0, 14, k))
            depth = 0.0
            rear_foot = lerp(90, 55, k)
        elif p < 0.8:
            k = (p - 0.2) / 0.6
            depth = 0.5 - 0.5 * math.cos(2 * math.pi * k)
            rear = (back_x, FLOOR - ANKLE_H - 14)
            rear_foot = 55
        else:
            k = (p - 0.8) / 0.2
            k = 0.5 - 0.5 * math.cos(math.pi * k)
            rear = (lerp(back_x, start_x, k), FLOOR - ANKLE_H - 26 * math.sin(math.pi * k) - lerp(14, 0, k))
            depth = 0.0
            rear_foot = lerp(55, 90, k)
        step = (rear[0] - start_x) / (back_x - start_x)
        hip_x = lerp(front_x - 22, (front_x + back_x) / 2 + 12, step)
        hip_y = lerp(STAND_HIP_Y + 2 + step * 10, FLOOR - ANKLE_H - 100, depth)
        hip = (hip_x, hip_y)
        t = 2 + 6 * depth
        if weighted:
            arms = ('fk', 2, 2)
            arms_f = ('fk', -2, -2)
        else:
            arms = ('fk', 6, 30)
            arms_f = ('fk', 0, 28)
        j = body(hip, t, arms, arms_f, ('ik', (front_x, FLOOR - ANKLE_H), (1, 0)),
                 ('ik', rear, (1, 0.6)), foot_f=rear_foot)

        def far_hand():
            if weighted:
                dumbbell(c, j['wrist_f'], near=False)

        def near_hand():
            if weighted:
                dumbbell(c, j['wrist_n'])
        draw_figure(c, j, hi=('thigh', 'glute'), far_hand=far_hand, near_hand=near_hand)
    return scene


def leg_press(p, c):
    e = ease(p)
    hip = (360, FLOOR - 96)
    t = -58
    ang = math.radians(-38)
    d = lerp(165, 82, e)
    ankle = (hip[0] + d * math.cos(ang), hip[1] + d * math.sin(ang))
    j = body(hip, t, ('ik', add(hip, (12, 10)), (1, 0.2)), ('ik', add(hip, (8, 10)), (1, 0.2)),
             ('ik', ankle, (0.2, -1)), ('ik', (ankle[0] - 4, ankle[1] + 3), (0.2, -1)),
             head_tilt=20, foot_n=-38 + 180, foot_f=-38 + 180)

    def behind():
        # rails and seat
        rail0 = (hip[0] + 40, hip[1] + 6)
        rail1 = (hip[0] + 300 * math.cos(ang), hip[1] + 300 * math.sin(ang))
        c.line(rail0, rail1, 8, MACHINE)
        c.rect(hip[0] - 70, hip[1] + 16, hip[0] + 40, FLOOR, MACHINE, 4)
        back_pad(c, hip, t)
        c.rotated_rect(add(ankle, (18 * math.cos(ang + math.pi / 2) * -0, 0)),
                       110, 16, math.degrees(ang) + 90, STEEL_LIGHT)

    def front():
        c.rotated_rect(add(ankle, (14 * math.cos(ang), 14 * math.sin(ang))),
                       96, 14, math.degrees(ang) + 90, STEEL)
    draw_figure(c, j, hi=('thigh', 'glute'), behind=behind, front=front)


# ======================================================================= bridges

def glute_bridge(single=False):
    def scene(p, c):
        e = ease(p)
        sh = (300, FLOOR - 17)
        theta = lerp(4, 33, e)
        r = math.radians(theta)
        hip = (sh[0] + L['torso'] * math.cos(r), sh[1] - L['torso'] * math.sin(r))
        t = t_from(hip, sh)
        tilt = -90 - t
        ankle = (530, FLOOR - 9)
        arm = ('fk', 88, 92)
        leg_n = ('ik', ankle, (0.2, -1))
        if single:
            a = 90 + theta + 8
            leg_f = ('fk', a, a)
        else:
            leg_f = ('ik', (ankle[0] - 4, ankle[1]), (0.2, -1))
        j = body(hip, t, arm, arm, leg_n, leg_f, head_tilt=tilt, foot_f=90 if not single else 90 + theta + 8 + 70)
        draw_figure(c, j, hi=('glute', 'thigh'), behind=lambda: mat(c, 200, 680))
    return scene


# ======================================================================= hinges

def rdl(weight='dumbbell'):
    def scene(p, c):
        e = ease(p)
        ax = 500
        hip = lerp(stand_hip(ax, dx=-6), (ax - 76, STAND_HIP_Y + 16), e)
        t = lerp(2, 72, e)
        sh = add(hip, tv(t, L['torso']))
        if weight == 'band':
            w = add(sh, (math.cos(math.radians(t)) * 16, math.sin(math.radians(t)) * 16))
            arms_n = ('ik', w, (0, 1))
            arms_f = ('ik', (w[0] - 3, w[1]), (0, 1))
        else:
            arms_n = ('fk', 2, 0)
            arms_f = ('fk', -1, -2)
        j = body(hip, t, arms_n, arms_f, ('ik', (ax, FLOOR - ANKLE_H), (1, 0)),
                 ('ik', (ax - 6, FLOOR - ANKLE_H), (1, 0)), head_tilt=-t * 0.15)

        def far_hand():
            if weight == 'dumbbell':
                dumbbell(c, j['wrist_f'], near=False)

        def near_hand():
            if weight == 'dumbbell':
                dumbbell(c, j['wrist_n'])

        def behind():
            if weight == 'band':
                band(c, (ax + 4, FLOOR - 4), j['shoulder'])

        def front():
            if weight == 'barbell':
                plate(c, add(j['wrist_n'], (0, 4)), r=38)
        draw_figure(c, j, hi=('thigh', 'glute'), far_hand=far_hand, near_hand=near_hand,
                    behind=behind, front=front)
    return scene


# ======================================================================= rows

def inverted_row(p, c):
    """Lying under a bar, heels on the floor, body straight; chest to bar."""
    e = ease(p)
    heel = (720, FLOOR - 12)
    total = LEG + L['torso']

    def shoulder(phi):
        r = math.radians(phi)
        return (heel[0] - total * math.cos(r), heel[1] - total * math.sin(r))

    bottom_phi = 16
    sb = shoulder(bottom_phi)
    bar = (sb[0] + 24, sb[1] - 116)
    # Distance to the bar shrinks then grows along the shoulder's arc, so scan
    # for the angle where the chest is closest to (about 38 px below) the bar.
    top_phi = min((bottom_phi + k * 0.25 for k in range(1, 240)),
                  key=lambda ph: abs(dist(shoulder(ph), bar) - 38))
    phi = lerp(bottom_phi, top_phi, e)
    r = math.radians(phi)
    hip = (heel[0] - LEG * math.cos(r), heel[1] - LEG * math.sin(r))
    legs = ('fk', 90 - phi, 90 - phi)
    j = body(hip, phi - 90, ('ik', bar, (0.5, 1)), ('ik', (bar[0] - 3, bar[1]), (0.5, 1)),
             legs, legs, foot_n=180 - phi, foot_f=180 - phi)

    def behind():
        c.rect(bar[0] - 5, bar[1], bar[0] + 5, FLOOR, MACHINE, 2)
        c.rect(bar[0] - 40, FLOOR - 8, bar[0] + 40, FLOOR, BENCH_DARK, 2)

    def front():
        c.circle(bar, 8, STEEL)
    draw_figure(c, j, hi=('back', 'uarm'), behind=behind, front=front)


def one_arm_row(p, c):
    e = ease(p)
    btop = FLOOR - 52
    hip = (400, btop - 92)
    t = 80
    sh = add(hip, tv(t, L['torso']))
    hang = (sh[0] + 4, sh[1] + 118)
    pulled = (sh[0] - 34, sh[1] + 28)
    w = lerp(hang, pulled, e)
    j = body(hip, t, ('ik', w, (-0.5, -1)), ('ik', (sh[0] + 18, btop - 7), (-1, 0)),
             ('ik', (350, FLOOR - ANKLE_H), (1, 0)), ('fk', 2, -90), foot_f=-90)

    def behind():
        bench(c, 360, 620, btop)

    def near_hand():
        dumbbell(c, j['wrist_n'])
    draw_figure(c, j, hi=('back', 'uarm'), behind=behind, near_hand=near_hand)


def seated_cable_row(p, c):
    e = ease(p)
    hip = (360, FLOOR - 44)
    t = lerp(18, -6, e)
    sh = add(hip, tv(t, L['torso']))
    reach = (sh[0] + 112, sh[1] + 34)
    pulled = (sh[0] + 22, sh[1] + 72)
    w = lerp(reach, pulled, e)
    plate_x = 560
    j = body(hip, t, ('ik', w, (-1, 0.1)), ('ik', (w[0] - 3, w[1]), (-1, 0.1)),
             ('ik', (plate_x - 14, FLOOR - 44), (0.1, -1)), ('ik', (plate_x - 16, FLOOR - 42), (0.1, -1)),
             foot_n=180 + 20, foot_f=180 + 20)
    pulley = (700, FLOOR - 52)

    def behind():
        c.rect(300, FLOOR - 30, 560, FLOOR - 16, BENCH_DARK, 5)
        c.rect(plate_x - 4, FLOOR - 80, plate_x + 10, FLOOR, STEEL_LIGHT, 3)
        cable_tower(c, 700, pulley[1])
        c.line(pulley, j['wrist_f'], 2.5, CABLE)

    def front():
        c.line(pulley, j['wrist_n'], 2.5, CABLE)
        handle(c, j['wrist_n'])
    draw_figure(c, j, hi=('back', 'uarm'), behind=behind, front=front)


def band_row(p, c):
    e = ease(p)
    ax = 450
    hip = stand_hip(ax, dx=-10, drop=8)
    t = 6
    sh = add(hip, tv(t, L['torso']))
    reach = (sh[0] + 118, sh[1] + 30)
    pulled = (sh[0] + 22, sh[1] + 62)
    w = lerp(reach, pulled, e)
    anchor = (700, sh[1] + 34)
    j = body(hip, t, ('ik', w, (-1, 0.1)), ('ik', (w[0] - 3, w[1]), (-1, 0.1)),
             stand_leg(ax + 26), stand_leg(ax - 26))

    def behind():
        c.rect(700, 40, 714, FLOOR, MACHINE, 2)
        band(c, anchor, j['wrist_f'])

    def front():
        band(c, anchor, j['wrist_n'])
        handle(c, j['wrist_n'])
    draw_figure(c, j, hi=('back', 'uarm'), behind=behind, front=front)


# ======================================================================= vertical pulls

def pullup(assisted=False):
    def scene(p, c):
        e = ease(p)
        bar = (488, 86)
        sh_low = (bar[0] - 8, bar[1] + 118)
        sh_high = (bar[0] - 20, bar[1] + 30)
        sh = lerp(sh_low, sh_high, e)
        t = -8
        hip = sub(sh, tv(t, L['torso']))
        if assisted:
            legs = ('fk', 70, -20)
        else:
            legs = ('fk', 12, -55)
        j = body(hip, t, ('ik', bar, (0.7, 1)), ('ik', (bar[0] - 3, bar[1]), (0.7, 1)), legs,
                 (legs[0], legs[1] - 6, legs[2] - 6), foot_n=legs[2] + 90, foot_f=legs[2] + 84)

        def behind():
            c.rect(bar[0] - 4, 0, bar[0] + 4, bar[1], MACHINE, 1)
            if assisted:
                c.rect(250, 60, 268, FLOOR, MACHINE, 3)
                k = j['knee_n']
                c.rect(k[0] - 36, k[1] + 8, k[0] + 30, k[1] + 24, BENCH_DARK, 6)
                c.line((259, k[1] + 16), (k[0] - 36, k[1] + 16), 6, MACHINE)

        def front():
            c.circle(bar, 8, STEEL)
        draw_figure(c, j, hi=('back', 'uarm'), behind=behind, front=front)
    return scene


def lat_pulldown(band_version=False):
    def scene(p, c):
        e = ease(p)
        if band_version:
            knee = (470, FLOOR - 13)
            hip = (474, FLOOR - 13 - L['thigh'])
            t = lerp(4, 12, e)
            legs = ('fk', -2, -92)
            anchor = (600, 30)
        else:
            hip = (440, FLOOR - 132)
            t = lerp(-6, -16, e)
            legs = ('ik', (550, FLOOR - ANKLE_H), (1, -0.3))
            anchor = (470, 34)
        sh = add(hip, tv(t, L['torso']))
        top = (sh[0] + 34, sh[1] - 116)
        low = (sh[0] + 30, sh[1] - 4)
        w = lerp(top, low, e)
        j = body(hip, t, ('ik', w, (0.3, 1)), ('ik', (w[0] - 3, w[1]), (0.3, 1)), legs, legs,
                 head_tilt=-4, foot_n=90 if not band_version else -90, foot_f=90 if not band_version else -90)

        def behind():
            if band_version:
                mat(c, 300, 640)
                c.rect(600, 20, 614, FLOOR, MACHINE, 2)
                band(c, anchor, j['wrist_f'])
            else:
                c.rect(380, 30, 400, FLOOR, MACHINE, 3)
                c.rect(380, 30, 480, 44, MACHINE, 3)
                seat(c, hip, height=hip[1] + 16)
                kp = add(j['knee_n'], (0, -24))
                c.rect(kp[0] - 18, kp[1] - 10, kp[0] + 18, kp[1] + 6, BENCH_DARK, 6)
                c.line(anchor, j['wrist_n'], 2.5, CABLE)

        def front():
            if band_version:
                band(c, anchor, j['wrist_n'])
            else:
                c.capsule((j['wrist_n'][0] - 6, j['wrist_n'][1]), (j['wrist_n'][0] + 14, j['wrist_n'][1] + 2), 7, STEEL)
        draw_figure(c, j, hi=('back', 'uarm'), behind=behind, front=front)
    return scene


# ======================================================================= arms

def curl(kind='dumbbell'):
    def scene(p, c):
        e = ease(p)
        ax = 470
        hip = stand_hip(ax)
        t = 0
        a2 = lerp(4, 148, e)
        arms_n = ('fk', -4, a2)
        arms_f = ('fk', -6, a2 - 4)
        j = body(hip, t, arms_n, arms_f, stand_leg(ax + 8), stand_leg(ax - 8))
        pulley = (690, FLOOR - 26)

        def behind():
            if kind == 'cable':
                cable_tower(c, 690, pulley[1])
                c.line(pulley, j['wrist_f'], 2.5, CABLE)
            if kind == 'band':
                band(c, (ax - 4, FLOOR - 4), j['wrist_f'])

        def far_hand():
            if kind == 'dumbbell':
                dumbbell(c, j['wrist_f'], near=False)
            if kind == 'hammer':
                hammer_db(c, j['elbow_f'], j['wrist_f'], near=False)

        def near_hand():
            if kind == 'dumbbell':
                dumbbell(c, j['wrist_n'])
            if kind == 'hammer':
                hammer_db(c, j['elbow_n'], j['wrist_n'])
            if kind == 'cable':
                handle(c, j['wrist_n'])

        def front():
            if kind == 'cable':
                c.line(pulley, j['wrist_n'], 2.5, CABLE)
            if kind == 'band':
                band(c, (ax + 6, FLOOR - 4), j['wrist_n'])
        draw_figure(c, j, hi=('uarm',), behind=behind, far_hand=far_hand,
                    near_hand=near_hand, front=front)
    return scene


def hammer_db(c, elbow, wrist, near=True):
    """Neutral-grip dumbbell seen from the side: a bar across the hand."""
    dx, dy = wrist[0] - elbow[0], wrist[1] - elbow[1]
    ang = math.degrees(math.atan2(dy, dx)) + 90
    col = STEEL if near else STEEL_LIGHT
    c.rotated_rect(wrist, 30, 7, ang, col)
    a = math.radians(ang)
    for s in (1, -1):
        end = (wrist[0] + s * 17 * math.cos(a), wrist[1] + s * 17 * math.sin(a))
        c.rotated_rect(end, 10, 22, ang, col)


def triceps_overhead(p, c):
    e = ease(p)
    ax = 470
    hip = stand_hip(ax)
    t = -2
    a2 = lerp(-24, -178, e)
    j = body(hip, t, ('fk', 172, a2), ('fk', 170, a2 - 2), stand_leg(ax + 8), stand_leg(ax - 8), head_tilt=6)

    def near_hand():
        dumbbell(c, j['wrist_n'])
    draw_figure(c, j, hi=('uarm',), near_hand=near_hand)


def pushdown(kind='cable'):
    def scene(p, c):
        e = ease(p)
        ax = 460
        hip = stand_hip(ax, dx=-8)
        t = 9
        a2 = lerp(88, 6, e)
        j = body(hip, t, ('fk', 4, a2), ('fk', 2, a2 - 2), stand_leg(ax + 14), stand_leg(ax - 14))
        pulley = (650, 118) if kind == 'cable' else (650, 70)

        def behind():
            if kind == 'cable':
                cable_tower(c, 650, pulley[1])
                c.line(pulley, j['wrist_f'], 2.5, CABLE)
            else:
                c.rect(644, 30, 656, FLOOR, MACHINE, 2)
                band(c, pulley, j['wrist_f'])

        def front():
            if kind == 'cable':
                c.line(pulley, j['wrist_n'], 2.5, CABLE)
                handle(c, j['wrist_n'])
            else:
                band(c, pulley, j['wrist_n'])
        draw_figure(c, j, hi=('uarm',), behind=behind, front=front)
    return scene


# ======================================================================= core

def plank(side=False):
    def scene(p, c):
        breath = math.sin(2 * math.pi * p)
        ankle = (210, FLOOR - 24)
        total = LEG + L['torso']
        sh_y_target = FLOOR - 80
        phi = math.degrees(math.asin((ankle[1] - sh_y_target) / total))
        phi += breath * (0.6 if not side else 1.6)
        r = math.radians(phi)
        hip = (ankle[0] + LEG * math.cos(r), ankle[1] - LEG * math.sin(r))
        legs = ('fk', phi - 90, phi - 90)
        t = 90 - phi
        support = ('fk', 0, 90)
        if side:
            arm_n = ('fk', 180, 180)
            arm_f = support
            foot = phi - 18
        else:
            arm_n = support
            arm_f = ('fk', -2, 90)
            foot = phi - 18
        j = body(hip, t, arm_n, arm_f, legs, legs, head_tilt=-4, foot_n=foot, foot_f=foot)
        draw_figure(c, j, hi=('core',), behind=lambda: mat(c, 140, 720))
    return scene


def dead_bug(p, c):
    hip = (470, FLOOR - 17)
    t = -90
    if p < 0.5:
        a, b = ease(p * 2, 0.12), 0.0
    else:
        a, b = 0.0, ease((p - 0.5) * 2, 0.12)
    # arms up to the ceiling; one reaches back overhead while the opposite leg extends
    arm_n = ('fk', lerp(180, 262, a), lerp(180, 264, a))
    arm_f = ('fk', lerp(178, 260, b), lerp(178, 262, b))
    leg_n = ('fk', lerp(180, 100, b), lerp(92, 100, b))
    leg_f = ('fk', lerp(178, 98, a), lerp(90, 98, a))
    j = body(hip, t, arm_n, arm_f, leg_n, leg_f, foot_n=lerp(180, 190, b), foot_f=lerp(180, 188, a))
    draw_figure(c, j, hi=('core',), behind=lambda: mat(c, 220, 720))


def cable_crunch(p, c):
    e = ease(p)
    knee = (430, FLOOR - 13)
    hip = lerp((432, FLOOR - 13 - L['thigh']), (418, FLOOR - 13 - L['thigh'] + 6), e)
    t = lerp(22, 82, e)
    head_pt = add(add(hip, tv(t, L['torso'])), tv(t + 10, 36))
    w = add(head_pt, (10, 12))
    pulley = (660, 90)
    j = body(hip, t, ('ik', w, (1, 0.3)), ('ik', (w[0] - 3, w[1]), (1, 0.3)),
             ('ik', knee, (0, 1)) if False else ('fk', 0, -90), ('fk', -2, -92), head_tilt=12,
             foot_n=-90, foot_f=-90)

    def behind():
        mat(c, 300, 600)
        cable_tower(c, 660, pulley[1])
        c.line(pulley, j['wrist_f'], 2.5, CABLE)

    def front():
        c.line(pulley, j['wrist_n'], 2.5, CABLE)
    draw_figure(c, j, hi=('core',), behind=behind, front=front)


# ======================================================================= coach extras

def front_raise(p, c):
    e = ease(p)
    ax = 470
    hip = stand_hip(ax)
    a = lerp(4, 92, e)
    j = body(hip, -2, ('fk', a, a + 4), ('fk', a - 3, a), stand_leg(ax + 8), stand_leg(ax - 8))
    draw_figure(c, j, hi=('delt',), near_hand=lambda: dumbbell(c, j['wrist_n']),
                far_hand=lambda: dumbbell(c, j['wrist_f'], near=False))


def calf_raise(p, c):
    e = ease(p)
    toe_x = 510
    rise = lerp(0, 24, e)
    foot_angle = math.degrees(math.asin(min(1, (FLOOR - 4 - (FLOOR - ANKLE_H - rise)) / L['foot']))) if rise > 0 else 90
    foot_a = 90 + (90 - foot_angle) * -1 if rise > 0 else 90
    # ankle sits so that the toe stays on the floor
    fa = math.radians(foot_a)
    ankle = (toe_x - L['foot'] * math.sin(fa), FLOOR - ANKLE_H - rise)
    hip = (ankle[0] - 4, STAND_HIP_Y - rise)
    j = body(hip, 0, ('fk', 0, 2), ('fk', -2, 0), ('ik', ankle, (1, 0)), ('ik', (ankle[0] - 4, ankle[1]), (1, 0)),
             foot_n=foot_a, foot_f=foot_a)
    draw_figure(c, j, hi=('shin',))


def leg_extension(p, c):
    e = ease(p)
    hip = (420, FLOOR - 118)
    t = -4
    a2 = lerp(-4, 82, e)
    j = body(hip, t, ('ik', add(hip, (16, 16)), (1, 0.3)), ('ik', add(hip, (12, 16)), (1, 0.3)),
             ('fk', 88, a2), ('fk', 86, a2 - 2), foot_n=a2 + 80, foot_f=a2 + 80)

    def behind():
        seat(c, hip, height=hip[1] + 18)
        back_pad(c, hip, t)

    def front():
        a = j['ankle_n']
        c.capsule((a[0] - 4, a[1] - 14), (a[0] - 4, a[1] + 14), 14, BENCH_DARK)
    draw_figure(c, j, hi=('thigh',), behind=behind, front=front)


# ======================================================================= more demonstrations (v10)

def lateral_raise(p, c):
    """Front view: a side view can't show arms lifting out to the sides."""
    e = ease(p)
    cx = 480
    hip_y = STAND_HIP_Y
    sh_y = hip_y - L['torso']
    half = 34                                   # half shoulder width
    a = lerp(8, 86, e)                          # arm angle from hanging down
    # legs and torso
    for s in (-1, 1):
        hip = (cx + s * 16, hip_y)
        knee = (cx + s * 18, hip_y + L['thigh'])
        ankle = (cx + s * 19, FLOOR - ANKLE_H)
        c.capsule(hip, knee, 24, NEAR)
        c.capsule(knee, ankle, 20, NEAR)
        c.capsule(ankle, (ankle[0] + s * 10, FLOOR - 3), 11, NEAR)
    c.capsule((cx, hip_y - 6), (cx, sh_y + 30), 58, NEAR)
    c.capsule((cx - half + 6, sh_y + 8), (cx + half - 6, sh_y + 8), 30, NEAR)
    c.capsule((cx, sh_y), (cx, sh_y - L['neck']), 14, NEAR)
    c.circle((cx, sh_y - L['neck'] - L['head']), L['head'], SKIN_HEAD)
    # arms: straight with a soft elbow, lifted out to the sides
    for s in (-1, 1):
        sh = (cx + s * half, sh_y + 6)
        r = math.radians(a)
        elbow = (sh[0] + s * L['uarm'] * math.sin(r), sh[1] + L['uarm'] * math.cos(r))
        r2 = math.radians(a - 8)
        wrist = (elbow[0] + s * L['farm'] * math.sin(r2), elbow[1] + L['farm'] * math.cos(r2))
        c.capsule(sh, elbow, 18, NEAR)
        c.capsule(elbow, wrist, 15, NEAR)
        c.circle(sh, 14, ACCENT)
        c.circle(wrist, 8.5, NEAR)
        dumbbell(c, wrist)


def dumbbell_fly(p, c):
    e = ease(p)
    hip = (470, BENCH_TOP - 16)
    sh = (hip[0] - L['torso'], hip[1])
    top = (sh[0] + 4, sh[1] - 120)
    low = (sh[0] + 8, sh[1] - 40)
    w = lerp(top, low, e)
    ankle = (548, FLOOR - 9)
    legs = ('ik', ankle, (1, -1))
    pref = (1, -0.2)
    j = body(hip, -90, ('ik', w, pref, 0.95), ('ik', (w[0] - 4, w[1]), pref, 0.95), legs, legs)
    draw_figure(c, j, hi=('chest',), behind=lambda: bench(c, 250, 560, BENCH_TOP),
                near_hand=lambda: dumbbell(c, j['wrist_n']),
                far_hand=lambda: dumbbell(c, j['wrist_f'], near=False))


def bench_dips(p, c):
    e = ease(p)
    hand = (372, BENCH_TOP - 4)
    arm = L['uarm'] + L['farm']
    sh = (hand[0] + 8, hand[1] - arm * lerp(0.96, 0.58, e))
    t = 4
    hip = sub(sh, tv(t, L['torso']))
    ankle = (hip[0] + 168, FLOOR - 9)
    legs = ('ik', ankle, (0.2, -1))
    pref = (-1, 0)
    j = body(hip, t, ('ik', hand, pref), ('ik', (hand[0] - 4, hand[1]), pref), legs,
             ('ik', (ankle[0] - 6, ankle[1]), (0.2, -1)))
    draw_figure(c, j, hi=('uarm',), behind=lambda: bench(c, 180, 390, BENCH_TOP))


def lying_leg_curl(p, c):
    e = ease(p)
    top = FLOOR - 120
    hip = (450, top - 17)
    t = 92
    a2 = lerp(-92, -205, e)
    arms = ('ik', (hip[0] + L['torso'] - 4, top - 2), (0, 1))
    j = body(hip, t, arms, arms, ('fk', -90, a2), ('fk', -91, a2 - 2), head_tilt=6,
             foot_n=a2 - 90, foot_f=a2 - 90)

    def behind():
        bench(c, 300, 640, top)

    def front():
        a = j['ankle_n']
        c.capsule((a[0], a[1] - 12), (a[0], a[1] + 12), 14, BENCH_DARK)
    draw_figure(c, j, hi=('thigh',), behind=behind, front=front)


def crunch(p, c):
    e = ease(p)
    hip = (470, FLOOR - 17)
    t = lerp(-90, -62, e)
    sh = add(hip, tv(t, L['torso']))
    head = add(sh, tv(t, L['neck'] + L['head']))
    hand = add(head, (6, -2))
    legs = ('ik', (566, FLOOR - 9), (0.1, -1))
    j = body(hip, t, ('ik', hand, (0.2, -1)), ('ik', (hand[0] - 3, hand[1]), (0.2, -1)),
             legs, ('ik', (562, FLOOR - 9), (0.1, -1)))
    draw_figure(c, j, hi=('core',), behind=lambda: mat(c, 260, 700))


def lying_leg_raise(p, c):
    e = ease(p)
    hip = (470, FLOOR - 17)
    a = lerp(91, 176, e)
    arms = ('fk', 92, 92)
    j = body(hip, -90, arms, arms, ('fk', a, a), ('fk', a - 1, a - 1), foot_n=a + 80, foot_f=a + 80)
    draw_figure(c, j, hi=('core', 'thigh'), behind=lambda: mat(c, 220, 720))


def mountain_climbers(p, c):
    hand = (600, FLOOR - 8)
    arm = L['uarm'] + L['farm']
    sh = (hand[0] - 4, hand[1] - arm * 0.96)
    t = 72
    hip = sub(sh, tv(t, L['torso']))
    back = (hip[0] - LEG * 0.97, FLOOR - 24)
    tuck = (hip[0] + 46, FLOOR - 46)
    k = 0.5 - 0.5 * math.cos(4 * math.pi * p)          # two drives per cycle
    first = p < 0.5
    near_t = lerp(back, tuck, k) if first else back
    far_t = back if first else lerp(back, tuck, k)
    pref = (0, 1)
    j = body(hip, t, ('ik', hand, (1, 0)), ('ik', (hand[0] - 4, hand[1]), (1, 0)),
             ('ik', near_t, pref), ('ik', (far_t[0] - 3, far_t[1]), pref), head_tilt=-4,
             foot_n=t - 18 - 90 + 90, foot_f=t - 18 - 90 + 90)
    draw_figure(c, j, hi=('core', 'thigh'), behind=lambda: mat(c, 160, 720))


def step_ups(p, c):
    e = ease(p)
    box_x0, box_x1, box_top = 500, 640, FLOOR - 92
    foot_box = (540, box_top - ANKLE_H)
    low_hip = (448, STAND_HIP_Y + 18)
    high_hip = (532, box_top - ANKLE_H - LEG * 0.99)
    hip = lerp(low_hip, high_hip, e)
    far_foot = lerp((436, FLOOR - ANKLE_H), (528, box_top - ANKLE_H), max(0.0, (e - 0.55) / 0.45))
    t = lerp(14, 2, e)
    arms = ('fk', lerp(-14, -4, e), lerp(-6, -2, e))
    j = body(hip, t, arms, arms, ('ik', foot_box, (1, 0)), ('ik', far_foot, (1, 0)))
    draw_figure(c, j, hi=('thigh', 'glute'), behind=lambda: c.rect(box_x0, box_top, box_x1, FLOOR, BENCH_DARK, 6))


def dumbbell_shrug(p, c):
    e = ease(p)
    ax = 470
    hip = stand_hip(ax)
    lift = lerp(0, 20, e)
    j = body(hip, 0, ('fk', 2, 2), ('fk', 0, 0), stand_leg(ax + 8), stand_leg(ax - 8),
             shoulder_shift=(0, -lift))
    draw_figure(c, j, hi=('back', 'delt'), near_hand=lambda: dumbbell(c, j['wrist_n']),
                far_hand=lambda: dumbbell(c, j['wrist_f'], near=False))


def face_pull(p, c):
    e = ease(p)
    ax = 430
    hip = stand_hip(ax, dx=-10)
    t = -6
    sh = add(hip, tv(t, L['torso']))
    pulley = (700, sh[1] - 4)
    w = lerp((sh[0] + 118, sh[1] + 10), (sh[0] + 34, sh[1] - 26), e)
    pref = (-0.6, -1)
    j = body(hip, t, ('ik', w, pref), ('ik', (w[0] - 4, w[1]), pref), stand_leg(ax + 22), stand_leg(ax - 18))

    def behind():
        cable_tower(c, 700, pulley[1])
        c.line(pulley, j['wrist_f'], 2.5, CABLE)

    def front():
        c.line(pulley, j['wrist_n'], 2.5, CABLE)
        handle(c, j['wrist_n'])
    draw_figure(c, j, hi=('delt', 'back'), behind=behind, front=front)


def brisk_walk(p, c):
    s = math.sin(2 * math.pi * p)
    swing = 26 * s
    knee_n = 34 * max(0.0, math.sin(2 * math.pi * p + 1.2))
    knee_f = 34 * max(0.0, -math.sin(2 * math.pi * p + 1.2))
    leg_n = ('fk', swing, swing - knee_n)
    leg_f = ('fk', -swing, -swing - knee_f)
    arm_n = ('fk', -22 * s, -22 * s + 34)
    arm_f = ('fk', 22 * s, 22 * s + 34)
    probe = body((470, 0), 4, arm_n, arm_f, leg_n, leg_f)
    lowest = max(probe['ankle_n'][1], probe['ankle_f'][1])
    hip = (470, FLOOR - ANKLE_H - lowest)
    j = body(hip, 4, arm_n, arm_f, leg_n, leg_f, foot_n=90 - knee_n * 0.3, foot_f=90 - knee_f * 0.3)
    draw_figure(c, j, hi=('thigh',))


def cat_cow(p, c):
    k = math.sin(2 * math.pi * p)                    # + cow (back dips, head up), - cat
    knee = (400, FLOOR - 13)
    hip = (400, FLOOR - 13 - L['thigh'] + 4 * k)
    hand = (530, FLOOR - 8)
    t = 90 - 10 + 6 * k
    sh = add(hip, tv(t, L['torso']))
    j = body(hip, t, ('ik', hand, (1, 0)), ('ik', (hand[0] - 4, hand[1]), (1, 0)),
             ('ik', knee, (0, 1)), ('ik', (knee[0] - 4, knee[1]), (0, 1)),
             head_tilt=-28 * k - 6, shoulder_shift=(0, 7 * k), foot_n=-90, foot_f=-90)
    draw_figure(c, j, hi=('back',), behind=lambda: mat(c, 250, 650))


def hamstring_stretch(p, c):
    e = ease(p, hold=0.2)
    ax = 470
    t = lerp(0, 72, e)
    hip = (ax - lerp(5, 34, e), STAND_HIP_Y + 2)
    sh = add(hip, tv(t, L['torso']))
    reach = (sh[0] + lerp(4, 40, e), min(FLOOR - 40, sh[1] + 118))
    arms = ('ik', reach, (0.5, 1))
    j = body(hip, t, arms, ('ik', (reach[0] - 4, reach[1]), (0.5, 1)),
             stand_leg(ax + 8), stand_leg(ax - 4))
    draw_figure(c, j, hi=('thigh',))


# ======================================================================= registry

EXERCISES = {
    # chest
    'Push-ups': (pushup_scene('standard'), 2.4),
    'Incline Push-ups': (pushup_scene('incline'), 2.4),
    'Knee Push-ups': (pushup_scene('knee'), 2.4),
    'Decline Push-ups': (pushup_scene('decline'), 2.4),
    'Dumbbell Bench Press': (bench_press('dumbbell'), 2.8),
    'Dumbbell Floor Press': (bench_press('floor'), 2.8),
    'Barbell Bench Press': (bench_press('barbell'), 2.8),
    'Chest Press Machine': (chest_press_machine, 2.6),
    'Resistance Band Chest Press': (band_chest_press, 2.4),
    # shoulders
    'Pike Push-ups': (pike_pushup, 2.6),
    'Dumbbell Shoulder Press': (overhead_press('dumbbell'), 2.6),
    'Overhead Press': (overhead_press('barbell'), 2.8),
    'Band Overhead Press': (overhead_press('band'), 2.6),
    # legs
    'Bodyweight Squats': (squat('bodyweight'), 2.8),
    'Reverse Lunges': (lunge(False), 3.4),
    'Goblet Squats': (squat('goblet'), 2.8),
    'Dumbbell Lunges': (lunge(True), 3.4),
    'Barbell Squats': (squat('barbell'), 3.0),
    'Leg Press': (leg_press, 2.8),
    'Band Squats': (squat('band'), 2.8),
    'Glute Bridges': (glute_bridge(False), 2.6),
    'Single-leg Glute Bridges': (glute_bridge(True), 2.6),
    'Dumbbell Romanian Deadlift': (rdl('dumbbell'), 3.2),
    'Barbell Romanian Deadlift': (rdl('barbell'), 3.2),
    'Band Good Mornings': (rdl('band'), 3.0),
    # back
    'Inverted Rows': (inverted_row, 2.6),
    'One-arm Dumbbell Row': (one_arm_row, 2.6),
    'Seated Cable Row': (seated_cable_row, 2.8),
    'Band Rows': (band_row, 2.6),
    'Pull-ups': (pullup(False), 3.0),
    'Assisted Pull-ups': (pullup(True), 3.0),
    'Lat Pulldown': (lat_pulldown(False), 2.8),
    'Band Lat Pulldown': (lat_pulldown(True), 2.6),
    # arms
    'Dumbbell Biceps Curl': (curl('dumbbell'), 2.4),
    'Cable Biceps Curl': (curl('cable'), 2.4),
    'Band Biceps Curl': (curl('band'), 2.4),
    'Close-grip Push-ups': (pushup_scene('close'), 2.4),
    'Dumbbell Triceps Extension': (triceps_overhead, 2.6),
    'Cable Triceps Pushdown': (pushdown('cable'), 2.2),
    'Band Triceps Pushdown': (pushdown('band'), 2.2),
    # core
    'Plank': (plank(False), 4.0),
    'Dead Bug': (dead_bug, 4.0),
    'Side Plank': (plank(True), 4.0),
    'Cable Crunch': (cable_crunch, 2.6),
    # camera-coach extras
    'Hammer Curl': (curl('hammer'), 2.4),
    'Front Raise': (front_raise, 2.6),
    'Calf Raise': (calf_raise, 2.0),
    'Seated Leg Extension': (leg_extension, 2.4),
    # v10
    'Lateral Raise': (lateral_raise, 2.6),
    'Dumbbell Fly': (dumbbell_fly, 2.8),
    'Bench Dips': (bench_dips, 2.4),
    'Lying Leg Curl': (lying_leg_curl, 2.4),
    'Crunch': (crunch, 2.2),
    'Lying Leg Raise': (lying_leg_raise, 2.8),
    'Mountain Climbers': (mountain_climbers, 1.4),
    'Step-ups': (step_ups, 2.8),
    'Dumbbell Shrug': (dumbbell_shrug, 2.0),
    'Face Pull': (face_pull, 2.4),
    'Brisk Walk': (brisk_walk, 1.1),
    'Cat-Cow Mobility': (cat_cow, 4.0),
    'Standing Hamstring Stretch': (hamstring_stretch, 4.0),
}
