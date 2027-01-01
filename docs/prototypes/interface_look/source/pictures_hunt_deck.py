import os
S=os.path.dirname(os.path.abspath(__file__))
src=open(S+'/gen.py').read(); ns={'__file__':S+'/gen.py'}
exec(src.split("for n,b in dict(")[0],ns)
CSS,im,people=ns['CSS'],ns['im'],ns['people']
def page(name,frame,W,H,l,t,w,h,paint,pos,body,extra=''):
    fade='linear-gradient(90deg,transparent,#000 %dpx,#000 %dpx,transparent)'%((6,w-30) if W==1280 else (60,w-90))
    css=CSS.replace('width:3840px;height:1050px;background:url(frame.png)',f'width:{W}px;height:{H}px;background:url({frame})')
    css+=f'.p{{left:{l}px;top:{t}px;width:{w}px;height:{h}px}}.cover{{-webkit-mask:{fade},linear-gradient(#0000 10px,#000 90px);-webkit-mask-composite:source-in}}.base{{background:#2b2118}}.paint{{background:url({paint}) {pos}/{w}px auto}}.g{{position:absolute;inset:0;background:linear-gradient(rgba(34,24,15,0) {int(h*.34)}px,rgba(34,24,15,.72) {int(h*.5)}px,rgba(38,27,18,.95) {int(h*.68)}px);-webkit-mask:{fade}}}'+extra
    open(f'{S}/{name}.html','w').write(f'<meta charset=utf8><style>{css}</style><div class="p"><div class="cover base"></div><div class="cover base"></div><div class="paint cover"></div><div class="g"></div>{body}</div>')
def head(x,y,name,quiet,sz=42): return f'<div class="a" style="left:{x}px;top:{y}px;display:flex;align-items:baseline;gap:16px"><span class="q" style="font-size:34px">‹</span><h1 style="font-size:{sz}px"><span class="u">{name}</span></h1><span class="q" style="font-size:34px">›</span><span class="q" style="margin-left:10px;white-space:nowrap">{quiet}</span></div>'
def fig(pic,big,small): return f'<div class="st" style="display:flex;align-items:flex-end;gap:12px;white-space:nowrap"><div style="display:flex;align-items:flex-end">{pic}</div><div style="padding-bottom:8px"><b style="font-size:38px;line-height:36px;display:block">{big}</b><span class="q" style="font-size:22px">{small}</span></div></div>'
def spin(lab,val): return f'<div style="padding-bottom:10px"><div class="lab">{lab}</div><div class="sp" style="font-size:28px"><i>‹</i><span>{val}</span><i>›</i></div></div>'
def row(x,r,items,b=24): return f'<div class="a" style="left:{x}px;right:{r}px;bottom:{b}px;display:flex;align-items:flex-end;justify-content:space-between">{"".join(items)}</div>'
go='<div class="go" style="position:static;%s">Start</div>'
def x(r,t): return f'<div class="x" style="right:{r}px;top:{t}px">✕</div>'
def ob(pic,name,num,h): return f'<div class="st" style="text-align:center;white-space:nowrap"><div style="height:{h}px;display:flex;align-items:flex-end;justify-content:center">{pic}</div><div class="n" style="font-size:22px;margin-top:5px;line-height:28px">{name}{" <b style=font-size:27px>"+num+"</b>" if num else ""}</div></div>'
U=lambda s:f'<span class="u">{s}</span>'
# hunt, 1920
page('g_hunt','f1920.png',1920,1080,440,762,1200,318,'boar.webp','50% 46%',
 head(62,126,'Wild Boar',U('Rushford'))+row(76,70,[fig(people(['hunter','hunter','hunter'],98,-62),'16','will go'),fig(im('meat',84),'+2.00','food a turn'),spin('Take','Best'),spin('Run by','You'),go%''])+x(64,124))
page('h_hunt_short','f1920.png',1920,1080,440,762,1200,318,'boar.webp','50% 46%',
 head(62,126,'Wild Boar',U('Rushford'))+row(76,250,[fig(people(['hunter','hunter'],98,-62)+'<img src="hunter.png" style="height:98px;margin-left:-62px;filter:grayscale(1);opacity:.3">','16','at work, '+U('7 spears short')),fig(im('meat',84),'+2.00','food a turn'),spin('Take','Best')])+f'<div class="a q" style="right:126px;top:132px">{U("Stop")}</div>'+x(64,124))
# Deck
page('i_deck_hunt','f1280.png',1280,800,440,486,840,314,'hare.webp','50% 44%',
 head(22,126,'Snow Hare Warren',U("Shepherd's Fold")+', 9 hexes away',34)+row(26,26,[fig(im('hunter',92),'1','will go'),fig(f'<span style="filter:grayscale(1);opacity:.45">{im("meat",70)}</span>','0','too far to carry'),spin('Take','Best'),go%'font-size:30px;padding:9px 26px 12px'],20)+x(26,124),'.q{font-size:21px}')
page('j_deck_crowded','f1280.png',1280,800,440,486,840,314,'village.webp','50% 52%',
 f'<div class="a" style="left:26px;top:112px;display:flex;align-items:baseline;gap:22px"><h1 style="font-size:34px">{U("Prairie steppe")}</h1><span class="q"><b style="color:#f3e8d2">120</b> idle hands</span></div>'+row(26,22,[ob(im('town',88),"Shepherd's Fold",'150',100),ob(im('herd',84),'Aurochs','14',100),ob(im('reaper',98),'Emmer <b style=font-size:27px>3</b> at work','',100),ob(im('stones',72),'Stone','25',100),ob(im('deadwood',70),'Wood','100',100),'<div style="font-size:34px;padding-bottom:56px;color:#d2c3a6">›</div>'],18)+x(26,112),'.q{font-size:21px}')
