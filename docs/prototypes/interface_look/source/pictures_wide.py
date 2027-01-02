import sys,os
S=os.path.dirname(os.path.abspath(__file__))
CSS='''
@font-face{font-family:A;src:url(Alegreya.ttf);font-weight:400 900}
@font-face{font-family:AS;src:url(AlegreyaSans-Regular.ttf);font-weight:400}
@font-face{font-family:AS;src:url(AlegreyaSans-Bold.ttf);font-weight:700}
*{box-sizing:border-box;margin:0}body{width:3840px;height:1050px;background:url(frame.png);position:relative;overflow:hidden;font-family:AS;color:#f3e8d2;font-feature-settings:"lnum"}
.p{position:absolute;left:462px;top:672px;width:1400px;height:378px}
.cover{position:absolute;inset:0;background:#2b2118;-webkit-mask:linear-gradient(90deg,transparent,#000 70px,#000 1290px,transparent),linear-gradient(#0000 20px,#000 130px);-webkit-mask-composite:source-in}
.paint{position:absolute;inset:0;background:url(plain.webp) 50% 47%/1400px auto;}
.dark{position:absolute;inset:0;background:linear-gradient(rgba(30,21,13,0) 0,rgba(30,21,13,.10) 90px,rgba(34,24,15,.62) 210px,rgba(38,27,18,.93) 300px)}
.shade{position:absolute;inset:0;background:radial-gradient(430px 190px at 190px 215px,rgba(30,21,13,.78),rgba(30,21,13,0))}
h1{font:500 42px A;letter-spacing:.3px;white-space:nowrap;text-shadow:0 2px 10px #000a}
.u{border-bottom:1px solid #d2c3a6;padding-bottom:1px}
.q{color:#d2c3a6;font-size:24px}
.a{position:absolute}
.o{position:absolute;bottom:26px;text-align:center;white-space:nowrap}
.o .im{height:150px;display:flex;align-items:flex-end;justify-content:center}
.o img,.st img{filter:drop-shadow(0 8px 7px #0009)}
.o .n{font-size:24px;margin-top:6px;line-height:28px;text-shadow:0 1px 5px #000}
.o b,.v b{font-size:31px}
.lit img{filter:drop-shadow(0 0 3px #e9c46a) drop-shadow(0 0 12px #e9c46acc)}
.lit .n{color:#fff6e2}
.tip{position:absolute;background:rgba(30,21,13,.93);padding:9px 16px;font-size:24px;white-space:nowrap}
.sp{font-size:30px;white-space:nowrap}.sp i{font-style:normal;color:#d2c3a6;padding:0 12px 0 0}.sp i+span+i,.sp span+i{padding:0 0 0 12px}
.lab{color:#d2c3a6;font-size:22px;margin-bottom:5px}
.go{position:absolute;background:#e3cfa0;color:#2a1d10;font:600 36px A;padding:12px 44px 15px;box-shadow:0 6px 18px #0008}
.x{position:absolute;right:88px;top:166px;font:300 40px AS}
.bad{color:#ffa587}
'''
def im(n,h): return f'<img src="{n}.png" style="height:{h}px">'
def obj(x,pic,name,num,cls='',w=190): return f'<div class="o {cls}" style="left:{x}px;width:{w}px"><div class="im">{pic}</div><div class="n">{name} <b>{num}</b></div></div>'
def spin(x,y,lab,val): return f'<div class="a" style="left:{x}px;top:{y}px"><div class="lab">{lab}</div><div class="sp"><i>‹</i><span>{val}</span><i>›</i></div></div>'
def people(names,h,gap=-34): return ''.join(f'<img src="{n}.png" style="height:{h}px;margin-left:{gap if i else 0}px">' for i,n in enumerate(names))
X='<div class="x">✕</div>'
def panel(body): return f'<div class="p"><div class="paint cover" style="background-color:#2b2118"></div><div class="dark cover" style="background-color:transparent"></div>{body}</div>'
DK='<div class="shade"></div>'
def land(hover=False,worked=False):
    b=DK+'<div class="a" style="left:86px;top:196px"><h1><span class="u">Alluvial plain</span></h1><div class="q" style="margin-top:14px"><b style="color:#f3e8d2">%s</b> idle hands</div></div>'%('22' if worked else '25')
    if worked: b+=obj(400,people(['reaper'],142)+'','Wild emmer <b>3</b> at work','',w=230)
    else: b+=obj(400,im('wheat',146),'Wild emmer','195','lit' if hover else '',w=200)
    b+=obj(628,im('stones',104),'Stone','25')+obj(846,im('deadwood',104),'Wood','100')
    b+=f'<div class="o" style="left:1084px;width:190px"><div class="im" style="opacity:.86">{im("store",138)}</div><div class="n">Build</div></div>'
    if hover: b+='<div class="tip" style="left:402px;top:120px">Gather wild emmer</div>'
    return b+X
HEAD='<div class="a" style="left:66px;top:148px;display:flex;align-items:baseline;gap:18px"><span class="q" style="font-size:34px">‹</span><h1><span class="u">Wild emmer and cotton fields</span></h1><span class="q" style="font-size:34px">›</span><span class="q" style="margin-left:12px"><span class="u">Rushford</span></span>%s</div>'
def fig(x,pic,big,small,w): return f'<div class="a" style="left:{x}px;bottom:30px;display:flex;align-items:flex-end;gap:14px;white-space:nowrap"><div class="im st" style="display:flex;align-items:flex-end">{pic}</div><div class="v" style="padding-bottom:12px"><b style="font-size:42px;line-height:38px;display:block">{big}</b><span class="q">{small}</span></div></div>'
BG='<div class="a" style="inset:0;background:linear-gradient(transparent 120px,rgba(34,24,15,.72) 175px,rgba(38,27,18,.9) 240px);-webkit-mask:linear-gradient(90deg,transparent,#000 70px,#000 1290px,transparent)"></div>'
def newjob():
    return BG+HEAD%''+fig(90,people(['reaper','walker'],122,-22),'2','will go',0)+fig(430,im('basket',88),'+0.23','food a turn',0)+spin(712,256,'Take','Best')+spin(900,256,'Run by','You')+'<div class="go" style="right:92px;bottom:40px">Start</div>'+X
def running(short=False):
    b=BG+HEAD%''
    if short: b+=fig(90,people(['reaper'],122)+'<img src="walker.png" style="height:122px;margin-left:-20px;opacity:.25;filter:grayscale(1)"><img src="stander.png" style="height:122px;margin-left:-6px;opacity:.25;filter:grayscale(1)">','<span class="u">1 of 3</span>','came',0)+fig(504,im('basket',88),'+0.16','food a turn',0)+spin(786,256,'Take','Best')
    else: b+=fig(90,people(['reaper','walker','stander'],122,-16),'3','at work',0)+fig(484,im('basket',88),'+0.48','food a turn',0)+spin(766,256,'Take','Best')+f'<div class="a" style="left:950px;bottom:28px;display:flex;align-items:flex-end;gap:14px"><div class="st">{im("patch",92)}</div><div style="padding-bottom:12px"><div class="lab">Next</div><span class="u" style="font-size:28px;white-space:nowrap">Tended patch</span></div></div>'
    return b+f'<div class="a q" style="right:150px;top:172px"><span class="u">Stop</span></div>'+X
for n,b in dict(a_hex=land(),b_hex_point=land(True),c_new_job=newjob(),d_hex_worked=land(False,True),e_running=running(),f_short=running(True)).items():
    open(f'{S}/{n}.html','w').write(f'<meta charset=utf8><style>{CSS}</style>{panel(b)}')
