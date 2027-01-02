import os
S=os.path.dirname(os.path.abspath(__file__)); src=open(S+'/gen3.py').read() if 'def big(' in open(S+'/gen3.py').read() else open(S+'/gen2.py').read()
ns={'__file__':S+'/gen3.py'}; exec(src[:src.rindex("\nfor n,b in dict(")+1],ns)
CSS,X,im,big=ns['CSS'],ns['X'],ns['im'],ns['big']
def pic(k,h,st=''): return f'<img src="b_{k}.png" style="height:{h}px;{st}">' if os.path.exists(f'{S}/b_{k}.png') else im(k,h,st)
CSS+='''
h1,h2{font-feature-settings:'lnum'}
.big,.b2{transform:translateY(78px)}.big{background:#2a1f16}
.under{position:absolute;left:462px;top:960px;width:1400px;height:90px;background:linear-gradient(90deg,transparent,#2a1f16 60px,#2a1f16 1340px,transparent)}
.g{position:absolute;left:86px;top:190px;width:800px;display:grid;grid-template-columns:repeat(4,200px);grid-auto-rows:168px}
.c{text-align:center;position:relative;padding-top:4px}.c .i{height:112px;display:flex;align-items:flex-end;justify-content:center}.c .i img{max-width:150px;object-fit:contain;filter:drop-shadow(0 6px 6px #0008)}
.c .t{font-size:24px;margin-top:5px;display:inline-block;padding-bottom:1px}.c.on .t{border-bottom:3px solid #e9c46a;font-weight:700}.c.dim .i{opacity:.38}.c.dim .t{color:#a99a80}
.c b{font-size:26px}
.tabs{position:absolute;left:90px;top:112px;display:flex;gap:34px;font-size:27px;color:#d2c3a6}.tabs .on{color:#f3e8d2;border-bottom:3px solid #e9c46a;font-weight:700}
.side{position:absolute;left:930px;top:120px;width:385px}
.side h2{font:500 36px A;margin:10px 0 2px}
'''
def cell(k,t,n='',cls='',h=104,bad=''): return f'<div class="c {cls}"><div class="i">{pic(k,h)}</div><div class="t">{t}{" <b>"+str(n)+"</b>" if n!="" else ""}</div>{"<div class=bad style=font-size:20px;line-height:20px>"+bad+"</div>" if bad else ""}</div>'
def sw(on): return f'<div class="a" style="right:210px;top:44px;display:flex;gap:34px;font-size:32px"><span style="{"border-bottom:3px solid #e9c46a;font-weight:700" if on==0 else "color:#d2c3a6"}">Standing</span><span style="{"border-bottom:3px solid #e9c46a;font-weight:700" if on==1 else "color:#d2c3a6"}">Build</span></div>'
def tabs(ws): return '<div class="tabs">'+''.join(f'<span class="{"on" if i==0 else ""}">{w}</span>' for i,w in enumerate(ws))+'</div>'
def pager(a,b): return f'<div class="a q" style="left:96px;bottom:60px;font-size:28px">‹ &nbsp;{a} of {b}&nbsp; ›</div>'
def standing():
    L=[('market','Market',0,'','falls in, 4 turns'),('rung_food_stores_storage_pit','Storage pit',1,'on',''),('rung_goods_stores_storehouse','Storehouse',2,'',''),('library','Library',3,'',''),
       ('smithy','Smithy',4,'',''),('kiln','Kiln',2,'',''),('workshop','Workshop',6,'',''),('rung_belief_monument','Monument',1,'',''),
       ('well','Well','','',''),('watchtower','Watchtower',2,'',''),('baths','Baths',1,'',''),('temple','Temple',3,'','')]
    b=sw(0)+tabs(['All','Stores','Making','Belief','Learning','Defence'])+'<div class="g">'+''.join(cell(k,t,n,c,bad=d) for k,t,n,c,d in L)+'</div>'
    b+=f'<div class="side"><div style="height:190px;display:flex;align-items:flex-end">{pic("rung_food_stores_storage_pit",180)}</div><h2>Storage pit</h2><div style="margin-top:12px"><b style="font-size:38px">212</b> <span class="q">of 400 food</span></div><div class="bar" style="width:330px;margin-top:8px"><div style="width:53%"></div></div>'
    b+=f'<div style="display:flex;align-items:flex-end;gap:16px;margin-top:20px">{pic("person_gather_3",112)}<div style="padding-bottom:10px"><b style="font-size:38px">1</b> <span class="q">looks after it</span></div></div>'
    b+=f'<div style="display:flex;align-items:center;gap:18px;margin-top:20px">{pic("rung_food_stores_granary",84)}<div><div class="q" style="font-size:22px">Next</div><div style="font-size:28px">Granary</div><div class="q" style="font-size:22px">80 work</div></div></div></div>'
    return big('12 buildings','Rushford',b,'Improve',pager(1,1) if 0 else '')
def build():
    L=[('library','Library','on'),('rung_food_stores_granary','Food store',''),('rung_goods_stores_storehouse','Goods store',''),('rung_belief_monument','Monument',''),
       ('workshop','Workshop',''),('kiln','Kiln',''),('smithy','Smithy',''),('well','Well',''),
       ('market','Market',''),('watchtower','Watchtower',''),('temple','Temple','dim'),('baths','Baths','dim')]
    b=sw(1)+tabs(['All','Stores','Making','Belief','Learning','Defence'])+'<div class="g">'+''.join(cell(k,t,'',c) for k,t,c in L)+'</div>'
    b+=f'<div class="side"><div style="height:220px;display:flex;align-items:flex-end">{pic("library",215)}</div><h2>Library</h2><div class="q">Your people learn faster.</div>'
    b+=f'<div style="display:flex;align-items:flex-end;gap:12px;margin-top:22px">{pic("goods_timber",62)}<b style="font-size:32px">30</b><span style="width:14px"></span>{pic("goods_stone",62)}<b style="font-size:32px">20</b></div>'
    b+=f'<div style="display:flex;align-items:flex-end;gap:16px;margin-top:20px">{pic("person_build",118)}<div style="padding-bottom:6px"><div class="sp"><i>‹</i><span>Rushford</span><i>›</i></div><div class="q" style="margin-top:4px">25 idle, about 12 turns</div></div></div></div>'
    return big('Build','Rushford',b,'Build',pager(1,2))
def today():
    L=[('rung_food_stores_storage_pit','Food store','on'),('rung_goods_stores_storehouse','Goods store',''),('rung_belief_monument','Monument','')]
    b=sw(1)+'<div class="g" style="top:150px;grid-template-columns:repeat(3,250px)">'+''.join(cell(k,t,'',c,140) for k,t,c in L).replace('class="i"','class="i" style="height:150px"').replace('max-width:150px','')+'</div>'
    b+=f'<div class="side" style="top:110px"><div style="height:170px;display:flex;align-items:flex-end">{pic("rung_food_stores_storage_pit",165)}</div><h2>Storage pit</h2><div class="q">Holds 400 food.</div>'
    b+=f'<div style="display:flex;align-items:flex-end;gap:16px;margin-top:14px">{pic("person_build",112)}<div style="padding-bottom:6px"><div class="sp"><i>‹</i><span>Rushford</span><i>›</i></div><div class="q" style="margin-top:4px">25 idle, 60 work</div></div></div></div>'
    return big('Build','Rushford',b,'Build',h=640)
def hexrow():
    b='<div class="a" style="left:86px;top:196px"><h1><span class="u">Prairie steppe</span></h1><div class="q" style="margin-top:14px"><b style="color:#f3e8d2">25</b> idle hands</div></div>'
    def o(x,p,n,w=170,c=''): return f'<div class="o {c}" style="left:{x}px;width:{w}px"><div class="im">{p}</div><div class="n">{n}</div></div>'
    grp=f'<div style="position:relative;width:210px;height:140px">{pic("library",92,"position:absolute;left:0;bottom:26px")}{pic("workshop",82,"position:absolute;right:-6px;bottom:30px")}{pic("kiln",88,"position:absolute;left:62px;bottom:-2px")}</div>'
    b+=o(364,pic('place_town',112),'Rushford <b>150</b>',160)+o(526,pic('deposit_stone',86),'Stone <b>40</b>',120)+o(648,pic('rung_belief_gathering_ground',80),'Sacred ground',160)
    b+=o(806,grp,'<b>12</b> buildings',210)+o(1014,pic('market',76),'Market <span class="bad" style="display:block;position:absolute;left:0;right:0;top:100%;font-size:20px;line-height:20px">falls in, 4 turns</span>',150)+o(1172,pic('person_build',122),'Build',110)
    return f'<div class="p"><div class="paint cover"></div><div class="dark cover" style="background-color:transparent"></div><div class="shade"></div>{b}{X}</div>'
for n,b in dict(t_hex=hexrow(),u_standing=standing(),v_build=build(),w_today=today()).items(): open(f'{S}/{n}.html','w').write(f'<meta charset=utf8><style>{CSS}</style>{"<div class=under></div>" if n!="t_hex" else ""}{b}')
