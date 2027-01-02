import os
S=os.path.dirname(os.path.abspath(__file__)); src=open(S+'/gen3.py').read() if os.path.exists(S+'/gen3.py') else ''
P='/Users/raywalker/source/falcon/.claude/worktrees/interface-look/docs/prototypes/interface_look/source/pictures_forms.py'
src=open(P).read(); ns={'__file__':S+'/x.py'}; exec(src[:src.index('for n,b in dict(k_band')],ns)
im=ns['im'];big=ns['big'];CSS=ns['CSS']+'''
.v{font-size:38px;font-weight:700;line-height:38px}.sp2{display:flex;gap:14px;align-items:center;font-size:32px}.sp2 i{font-style:normal;color:#d2c3a6}
.rg{width:180px;text-align:center}.rg .t{font-size:24px;margin-top:8px}.rg.off{opacity:.5}
'''
def spin(w,lab=''): return (f'<div class="q">{lab}</div>' if lab else '')+f'<div class="sp2"><i>‹</i><span>{w}</span><i>›</i></div>'
def stp(w,lab=''): return (f'<div class="q">{lab}</div>' if lab else '')+f'<div class="sp2"><i>−</i><b>{w}</b><i>+</i></div>'
def crew(ks,h): return '<div style="display:flex;align-items:flex-end">'+''.join(im(k,h,'margin-right:-22px') for k in ks)+'</div>'
def chart(w=540,h=250):
    return f'''<svg width="{w}" height="{h+40}" style="overflow:visible"><path d="M0 {h} L60 {h*.62} L140 {h*.28} L{w/2} {h*.1} L400 {h*.3} L470 {h*.58} L{w} {h} Z" fill="#4a3d2f"/><path d="M0 {h} L60 {h*.62} L140 {h*.28} L{w/2} {h*.1} L400 {h*.3} L470 {h*.58} L{w} {h}" fill="none" stroke="#f3e1b4" stroke-width="2"/><rect width="70" height="{h}" fill="#5a3a2d" opacity=".8"/><text x="6" y="{h-10}" fill="#e09a80" font-size="20" font-family="AS">dies out</text><line x1="{w/2}" x2="{w/2}" y1="0" y2="{h}" stroke="#e9c46a" stroke-width="4"/><circle cx="486" cy="{h*.66}" r="7" fill="#f3e8d2"/><text x="498" y="{h*.62}" fill="#f3e8d2" font-size="20" font-family="AS">now</text></svg>'''
def p1(title,sub,ks,n,verb,good,rate,settle,kit,kitn,short,go):
    b=f'<div class="a" style="left:96px;top:130px;display:flex;align-items:flex-end;gap:44px">{crew(ks,170)}<div style="padding-bottom:20px"><span class="v" style="font-size:52px">{n}</span> <span class="q" style="font-size:26px">{verb}</span><div style="height:10px"></div>{stp("any","At most")}</div></div>'
    b+=f'<div class="a" style="left:96px;top:352px;display:flex;align-items:center;gap:26px">{im(good,110)}<div><span class="v">{rate}</span> <span class="q" style="font-size:24px">food a turn</span><div class="q" style="margin-top:6px">{settle}</div></div></div>'
    b+=f'<div class="a" style="left:96px;top:500px;display:flex;align-items:center;gap:26px">{im(kit,96)}<div>{spin(kitn)}<div class="q" style="margin-top:6px">{short}</div></div></div>'
    b+=f'<div class="a" style="left:480px;top:508px">{spin("Normal","Priority")}</div>'
    b+=f'<div class="a" style="left:730px;top:134px;display:flex;justify-content:space-between;width:540px;align-items:flex-end"><div>{spin("Best","Take")}</div><div>{stp("50%","Leave standing")}</div></div><div class="a" style="left:730px;top:250px">{chart()}</div>'
    return big(title,sub,b,go,'<div class="a q" style="left:96px;bottom:56px;font-size:28px">‹ &nbsp;1 of 2&nbsp; ›</div>',h=780)
def rung(k,h,t,l,act='',off=''):
    return f'<div class="rg {off}"><div style="height:130px;display:flex;align-items:flex-end;justify-content:center">{im(k,h)}</div><div class="t">{t}</div><div class="q">{l}</div>{f"<span class=u style=font-size:24px>{act}</span>" if act else ""}</div>'
def p2():
    b=f'<div class="a" style="left:96px;top:130px"><div class="sec">Improve</div><div style="display:flex;gap:14px">{rung("plant_wild_emmer",110,"Wild","now")}{rung("rung_plant_tended",120,"Tended patch","50 work","Build")}{rung("rung_plant_farm",120,"Farm","ground won’t take seed","","off")}</div></div>'
    b+=f'<div class="a q" style="left:96px;top:450px;font-size:24px">A tended patch would give 1.2 food a turn</div>'
    rows=[('plant_wild_emmer','Wild grain','+0.41 food',45),('plant_wild_tubers','Ground nut','+0.27 food',30),('plant_oak_mast','Oak mast','+0.23 food',25)]
    b+='<div class="a" style="left:730px;top:130px"><div class="sec">Carry home</div>'+''.join(f'<div class="row" style="height:84px"><span class="i" style="width:96px">{im(k,70)}</span><span class="nm" style="width:220px"><span class="u" style="border-bottom:3px solid #e9c46a">{n}</span></span><span class="h" style="width:170px;font-size:24px">{r}</span><span style="font-size:24px">{s}%</span></div>' for k,n,r,s in rows)+'</div>'
    return big('Wild grain and ground nut','Ashfell, 90 of 100 standing',b,'Start','<div class="a q" style="left:96px;bottom:56px;font-size:28px">‹ &nbsp;2 of 2&nbsp; ›</div>',h=680)
def hexb():
    def th(k,h,t,n,l): return f'<div style="display:flex;gap:26px;align-items:center;height:130px"><div style="width:130px;text-align:center">{im(k,h)}</div><div><span class="u" style="font-size:28px">{t}</span><div><span class="v" style="font-size:32px">{n}</span> <span class="q">{l}</span></div></div></div>'
    b='<div class="a" style="left:96px;top:130px">'+th('person_gather_2',118,'Wild grain and ground nut','7 hands','+1.0 food a turn')+th('animal_deer',110,'Red deer','19','of 22')+th('goods_fodder',80,'Grazing','240','of 240')+'</div>'
    b+='<div class="a" style="left:730px;top:130px"><div class="sec">What grows here</div><div style="display:flex;gap:14px">'+rung("plant_wild_emmer",96,"Wild grain","45%")+rung("plant_wild_tubers",96,"Ground nut","30%")+rung("plant_oak_mast",96,"Oak mast","25%")+'</div><div style="height:30px"></div><div class="sec">The ground</div><div class="row" style="height:42px"><span class="q" style="width:190px">Work on it</span>does not tire</div><div class="row" style="height:42px"><span class="q" style="width:190px">Tended patch</span>60% built, 11 turns</div></div>'
    return big('Prairie steppe','Verdant Basin, fertile, hospitable, temperate 18 °C',b,'X',h=700).replace('<div class="go" style="right:92px;bottom:54px">X</div>','')
B=dict(p_big=p1('Wild grain and ground nut','Ashfell, 90 of 100 standing',['person_gather','person_gather_2','person_gather_3'],3,'will go','goods_food','+0.90','0.15 once it settles','item_baskets','Harvesting kit','2 of 3 ready','Start'),
 q_bighunt=p1('Red deer','Ashfell, 19 of 22 here',['person_hunt','person_hunt_2','person_hunt_3'],3,'will go','goods_meat','+0.91','0.03 once it settles','item_spears','Stalking kit','','Start'),r_big2=p2(),s_bighex=hexb())
for n,b in B.items(): open(f'{S}/{n}.html','w').write(f'<meta charset=utf8><style>{CSS}</style>{b}')
