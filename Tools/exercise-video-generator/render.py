import re, subprocess, sys, os
from multiprocessing import Pool
from rig import Canvas, W, H
from exercises import EXERCISES

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out')
FPS = 30

def slug(name):
    return re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-')

def render(name):
    f, dur = EXERCISES[name]
    per_rep = round(dur * FPS)
    frames = per_rep * 2
    path = os.path.join(OUT, slug(name) + '.mp4')
    proc = subprocess.Popen(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24',
                             '-s', f'{W}x{H}', '-r', str(FPS), '-i', '-',
                             '-c:v', 'libx264', '-preset', 'slow', '-crf', '27', '-pix_fmt', 'yuv420p',
                             '-profile:v', 'main', '-movflags', '+faststart', '-an', path],
                            stdin=subprocess.PIPE)
    for k in range(frames):
        p = (k % per_rep) / per_rep
        c = Canvas(); f(p, c)
        proc.stdin.write(c.image().tobytes())
    proc.stdin.close(); proc.wait()
    return name, os.path.getsize(path), frames / FPS

if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    names = list(EXERCISES)
    with Pool(os.cpu_count()) as pool:
        for name, size, secs in pool.imap_unordered(render, names):
            print(f'{slug(name):34s} {secs:4.1f}s {size/1024:6.0f} KB')
