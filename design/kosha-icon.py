from PIL import Image, ImageDraw, ImageFilter
S=2048; pad=100
img=Image.new("RGBA",(S,S),(0,0,0,0))
sh=Image.new("RGBA",(S,S),(0,0,0,0)); ImageDraw.Draw(sh).rounded_rectangle([pad,pad+24,S-pad,S-pad+24],radius=430,fill=(0,0,0,70))
img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(36)))
tile=Image.new("RGBA",(S,S)); td=ImageDraw.Draw(tile)
for y in range(S):
    t=y/S; td.line([(0,y),(S,y)],fill=(int(254-5*t),int(250-7*t),int(247-10*t),255))
m=Image.new("L",(S,S),0); ImageDraw.Draw(m).rounded_rectangle([pad,pad,S-pad,S-pad],radius=430,fill=255)
img.paste(tile,(0,0),m)
mark=Image.open("mark_full.png"); target=1150
sc=target/max(mark.size); mk=mark.resize((round(mark.width*sc),round(mark.height*sc)),Image.LANCZOS)
img.alpha_composite(mk,((S-mk.width)//2,(S-mk.height)//2+10))
img=img.resize((1024,1024),Image.LANCZOS); img.save("kosha_icon_1024.png")
img.save("AppIcon.icns",sizes=[(16,16),(32,32),(64,64),(128,128),(256,256),(512,512),(1024,1024)])
