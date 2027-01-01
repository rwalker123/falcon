import os,re
S=os.path.dirname(os.path.abspath(__file__)); src=open(S+'/gen.py').read()
ns={'__file__':S+'/gen.py'}; exec(src[:src.index("for n,b in dict(")].replace('font-size:28px;white-space:n\n','font-size:28px;white-space:n\n'),ns)
CSS=ns['CSS'];X=ns['X']
O='file:///Users/raywalker/source/falcon/.claude/worktrees/interface-look/clients/godot_thin_client/assets/objects/'
def im(k,h,st=''): return f'<img src="{O}{k}.webp" style="height:{h}px;{st}">'
CSS+='''
.big{position:absolute;left:462px;top:150px;width:1400px;height:810px;background:rgba(43,32,23,.95);-webkit-mask:linear-gradient(90deg,transparent,#000 60px,#000 1340px,transparent),linear-gradient(transparent,#000 40px,#000 770px,transparent);-webkit-mask-composite:source-in}
.b2{position:absolute;left:462px;top:150px;width:1400px;height:810px}
.b2 .x{top:44px}
.ch{text-align:center;width:150px;opacity:.55}.ch.on{opacity:1}.ch .t{font-size:26px;margin-top:8px;display:inline-block;padding-bottom:3px}.ch.on .t{border-bottom:3px solid #e9c46a;font-weight:700}
.row{display:flex;align-items:center;height:66px;font-size:26px;width:560px}.row .i{width:78px;text-align:center}.row .nm{width:150px}.row .h{width:120px;color:#d2c3a6;font-size:22px}.row .s{display:flex;gap:20px;align-items:center;font-size:30px;width:150px;justify-content:center}.row .s i{font-style:normal;color:#d2c3a6}.row .al{color:#d2c3a6;font-size:22px;border-bottom:1px solid #d2c3a6}
.sec{font:500 30px A;color:#f3e8d2;margin-bottom:12px}
.bar{height:8px;background:#5a4936;width:520px}.bar div{height:8px;background:#f3e1b4}
.st2{display:flex;align-items:center;gap:22px;font-size:40px;font-weight:700}.st2 i{font-style:normal;font-weight:400;color:#d2c3a6;font-size:36px}
'''
def grp(x,k,n,w,h=132,wd=160): return f'<div class="o" style="left:{x}px;width:{wd}px"><div class="im">{im(k,h)}</div><div class="n"><b>{n}</b> {w}</div></div>'
def band():
    v=ns['panel']('').replace('plain.webp','village.webp') if False else None
    b='<div class="a" style="left:86px;top:140px;right:150px;display:flex;align-items:baseline;gap:18px"><h1><span class="u">Rushford</span></h1><span class="q">Aldous speaks for the elders</span><span style="flex:1"></span>'+''.join(f'<span class="u" style="font-size:26px">{w}</span>' for w in ('Move','Scout','Trade','Split'))+'</div><div class="x" style="top:132px">✕</div>'
    xs=[80,262,440,616,800]
    b+=grp(xs[0],'person_gather_3',42,'gathering',118)+grp(xs[1],'person_stone',5,'stone',118)+grp(xs[2],'person_build',1,'building',118)+grp(xs[3],'person_idle',25,'idle',112,180)
    b+=f'<div class="a" style="left:850px;bottom:30px;display:flex;align-items:center;gap:14px">{im("goods_food",84)}<div><b style="font-size:38px;line-height:36px;display:block">46 turns</b><span class="q">of food</span></div></div>'
    b+='<div class="a" style="left:1134px;bottom:30px"><b style="font-size:38px;line-height:36px;display:block">96%</b><span class="q">morale, rising</span></div>'
    return f'<div class="p"><div class="paint cover" style="background-image:url(village.webp)"></div><div class="dark cover" style="background-color:transparent"></div>{ns["BG"]}{b}</div>'
def big(title,sub,body,go,pg='',h=810):
    t=960-h
    return f'<div class="big" style="top:{t}px;height:{h}px;-webkit-mask:linear-gradient(90deg,transparent,#000 60px,#000 1340px,transparent),linear-gradient(transparent,#000 40px,#000 {h-40}px,transparent);-webkit-mask-composite:source-in"></div><div class="b2" style="top:{t}px;height:{h}px"><div class="a" style="left:86px;top:38px;display:flex;gap:18px;align-items:baseline"><h1>{title}</h1><span class="q">{sub}</span></div>{X}{body}{pg}<div class="go" style="right:92px;bottom:54px">{go}</div></div>'
def step(x,y,n,lab): return f'<div class="a" style="left:{x}px;top:{y}px"><div class="st2"><i>−</i>{n}<i>+</i></div><div class="q" style="margin-top:4px">{lab}</div></div>'
def choice(items,on): return '<div style="display:flex;gap:14px">'+''.join(f'<div class="ch {"on" if i==on else ""}"><div style="height:110px;display:flex;align-items:flex-end;justify-content:center">{im(k,h)}</div><span class="t">{t}</span></div>' for i,(k,t,h) in enumerate(items))+'</div>'
def goods(rows): return ''.join(f'<div class="row"><span class="i">{im(k,50)}</span><span class="nm">{n}</span><span class="h">{h}</span><span class="s"><i>−</i>{v}<i>+</i></span><span class="al">All</span></div>' for k,n,h,v in rows)
G=[('goods_food','Food','84 held',6),('goods_fodder','Hay','41 held',0),('goods_hide','Hide','20 held',2),('goods_stone','Stone','9 held',0)]
CH=[('kit_tools','Keep the pack',96),('goods_food','Give',96),('goods_hide','Offer a trade',96)]
def scout(on):
    b=f'<div class="a" style="left:110px;top:130px">{im("person_scout",270)}</div>'+step(330,170,2,'go, of 73 idle')
    b+=f'<div class="a" style="left:320px;top:290px;display:flex;align-items:center;gap:20px">{im("item_wayfinding",96)}<div><div class="sp"><i>‹</i><span>Ranging kit</span><i>›</i></div><div class="q" style="margin-top:4px">sees 9 hexes</div></div></div>'
    b+=f'<div class="a" style="left:730px;top:148px"><div class="lab" style="font-size:24px">If they meet strangers</div><div class="sp" style="font-size:34px"><i>‹</i><span>{"Give them" if on else "Keep the pack"}</span><i>›</i></div></div>'
    if on: b+=f'<div class="a" style="left:730px;top:262px"><div class="bar"><div style="width:40%"></div></div><div class="q" style="margin:6px 0 2px">8 of 20 carried</div>{goods(G[:4])}</div>'
    return big('Scouting party','from Rushford',b,'Choose where',h=760 if on else 560)
def trade():
    b=f'<div class="a" style="left:96px;top:130px;display:flex;align-items:center;gap:20px">{im("place_village",120)}<div><div class="lab">To</div><span class="u" style="font-size:32px">Brackwater</span><div class="q">9 hexes away</div></div></div>'
    b+=f'<div class="a" style="left:470px;top:124px;display:flex;align-items:flex-end;gap:20px">{im("party_trade",140)}</div>'+step(690,176,3,'go, of 73 idle')
    b+='<div class="a sp" style="left:960px;top:186px"><div class="lab">As</div><i>‹</i><span>A trade</span><i>›</i></div>'
    b+=f'<div class="a" style="left:96px;top:300px"><div class="sec">You give</div><div class="bar"><div style="width:27%"></div></div><div class="q" style="margin:6px 0 0">8 of 30 carried</div>{goods(G[:4])}</div>'
    b+=f'<div class="a" style="left:730px;top:300px"><div class="sec">You ask for</div><div style="height:44px"></div>{goods([("goods_stone","Flint","",5),("goods_hide","Hide","",0),("goods_cordage","Cord","",0),("goods_grape","Grapes","",0)]).replace("All","")}</div>'.replace('<span class="al"></span>','')
    return big('Trade party','from Rushford',b,'Propose','<div class="a q" style="left:96px;bottom:56px;font-size:28px">‹ &nbsp;1 of 2&nbsp; ›</div>')
def split():
    b=f'<div class="a" style="left:130px;top:150px;text-align:center;width:430px">{im("place_town",230)}<div style="font-size:52px;font-weight:700;margin-top:26px">116</div><div class="q">stay in Rushford</div></div>'
    b+=f'<div class="a" style="left:780px;top:150px;text-align:center;width:430px">{im("party_found",250)}<div class="st2" style="justify-content:center;font-size:52px;margin-top:8px"><i>−</i>4<i>+</i></div><div class="q">go and make a new home</div></div>'
    return big('New band','from Rushford',b,'Form the band',h=700)
for n,b in dict(k_band=band(),l_scout=scout(0),m_scout_give=scout(1),n_trade=trade(),o_split=split()).items(): open(f'{S}/{n}.html','w').write(f'<meta charset=utf8><style>{CSS}</style>{b}')
