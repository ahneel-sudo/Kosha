# Kosha mark from the supplied logo: dark-green cloud, green folder in front,
# white arrow rising from the folder into the cloud. Drawn as vector shapes at 4x.
import numpy as np, cv2
from PIL import Image, ImageDraw
import sys
DARK = "--dark" in sys.argv
# Light: the logo's own greens. Dark: lighter greens that stay visible on #1F1F21.
CLOUD=(0x2F,0x8F,0x65) if DARK else (1,90,55); FOLDER=(0x67,0xD9,0xA6) if DARK else (1,147,101); WHITE=(255,255,255)
K=4; N=1000*K
def s(v): return int(v*K)
def mask(draw_fn):
    m=Image.new("L",(N,N),0); draw_fn(ImageDraw.Draw(m)); return np.array(m)
def cloud(d):
    for cx,cy,r in [(250,520,175),(500,365,255),(755,505,185)]:
        d.ellipse([s(cx-r),s(cy-r),s(cx+r),s(cy+r)],fill=255)
    d.rounded_rectangle([s(75),s(515),s(940),s(695)],radius=s(175),fill=255,corners=(False,False,True,True))
def folder(d):
    d.rounded_rectangle([s(215),s(560),s(470),s(700)],radius=s(45),fill=255,corners=(True,True,False,False))  # tab
    d.polygon([(s(400),s(560)),(s(470),s(560)),(s(540),s(625)),(s(400),s(625))],fill=255)  # tab slope
    d.rounded_rectangle([s(215),s(615),s(785),s(945)],radius=s(55),fill=255,corners=(False,True,True,True))          # body
def arrow(d):
    d.rectangle([s(472),s(400),s(528),s(625)],fill=255)
    d.polygon([(s(410),s(420)),(s(590),s(420)),(s(500),s(305))],fill=255)
c=mask(cloud); f=mask(folder); a=mask(arrow)
gap=s(30)
k=cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(2*gap+1,2*gap+1))
halo=cv2.dilate(np.maximum(f,a),k)
cloud_vis=np.minimum(c,255-halo)
arrow_vis=np.minimum(a,255-f)
def layer(m,col):
    img=np.zeros((N,N,4),np.uint8); img[...,:3]=col; img[...,3]=m; return Image.fromarray(img,"RGBA")
mark=Image.new("RGBA",(N,N),(0,0,0,0))
for m,col in [(cloud_vis,CLOUD),(f,FOLDER)]: mark.alpha_composite(layer(m,col))
bbox=mark.getbbox(); mark=mark.crop(bbox)
out = "../Resources/KoshaMark-dark.png" if DARK else "../Resources/KoshaMark.png"
sc = 384 / max(mark.size)
mark.resize((round(mark.width * sc), round(mark.height * sc)), Image.LANCZOS).save(out)
if not DARK: mark.save("mark_full.png")  # used by kosha-icon.py
print(out, mark.size)
