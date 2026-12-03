import math

def cr(points, closed=True, t=0.5):
    """Catmull-Rom spline through points -> SVG cubic path (smooth, no sharp corners)."""
    p = points
    n = len(p)
    out = [f"M {p[0][0]:.1f} {p[0][1]:.1f}"]
    rng = range(n) if closed else range(n - 1)
    for i in rng:
        p0 = p[(i - 1) % n] if closed or i > 0 else p[0]
        p1 = p[i]
        p2 = p[(i + 1) % n]
        p3 = p[(i + 2) % n] if closed or i + 2 < n else p[-1]
        c1 = (p1[0] + (p2[0] - p0[0]) * t / 3, p1[1] + (p2[1] - p0[1]) * t / 3)
        c2 = (p2[0] - (p3[0] - p1[0]) * t / 3, p2[1] - (p3[1] - p1[1]) * t / 3)
        out.append(f"C {c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]:.1f} {p2[1]:.1f}")
    if closed: out.append("Z")
    return " ".join(out)

def poly_round(points, r=6):
    """Polygon with rounded corners (quadratic at each vertex)."""
    n=len(points); out=[]
    for i in range(n):
        a=points[i-1]; b=points[i]; c=points[(i+1)%n]
        def towards(p,q,d):
            dx,dy=q[0]-p[0],q[1]-p[1]; L=math.hypot(dx,dy) or 1; d=min(d,L/2)
            return (p[0]+dx/L*d,p[1]+dy/L*d)
        s=towards(b,a,r); e=towards(b,c,r)
        out.append(("M" if i==0 else "L")+f" {s[0]:.1f} {s[1]:.1f} Q {b[0]:.1f} {b[1]:.1f} {e[0]:.1f} {e[1]:.1f}")
    return " ".join(out)+" Z"

def lens(cx,cy,rx,ry,rot=-28):
    t=f'transform="rotate({rot} {cx} {cy})"'
    return (f'<ellipse cx="{cx}" cy="{cy}" rx="{rx}" ry="{ry}" fill="url(#bezel)" {t}/>'
            f'<ellipse cx="{cx}" cy="{cy}" rx="{rx*0.72:.1f}" ry="{ry*0.72:.1f}" fill="#141a21" {t}/>'
            f'<ellipse cx="{cx}" cy="{cy}" rx="{rx*0.52:.1f}" ry="{ry*0.52:.1f}" fill="url(#lensG)" {t}/>'
            f'<ellipse cx="{cx-rx*0.18:.1f}" cy="{cy-ry*0.2:.1f}" rx="{rx*0.16:.1f}" ry="{ry*0.12:.1f}" fill="#ffffff" opacity="0.85" {t}/>')

# ---------------- shapes (crop coords, 960x620 photo crop) ----------------
FW = (486, 500, 82, 100)   # front wheel cx, cy, rx, ry
RW = (900, 427, 50, 84)

body = [
 (40,532),(24,492),(20,440),(24,392),(34,350),(50,318),(72,294),(110,264),(150,248),(180,240),
 (260,180),(330,140),(400,121),(470,110),(560,106),(660,107),(760,111),(830,124),(870,142),
 (892,175),(910,228),(930,282),(946,325),(953,368),
 # rear arch (top over rear wheel)
 (952,392),(944,362),(926,343),(900,337),(874,345),(856,368),(848,402),(842,440),
 # sill
 (760,458),(660,476),(578,492),
 # front arch
 (574,470),(566,438),(548,408),(522,390),(492,383),(462,390),(438,410),(422,442),(412,490),(408,528),
 # bumper bottom
 (330,542),(220,548),(120,545),(70,540),
]

fascia = [  # front plane (darker)
 (40,532),(24,492),(20,440),(24,392),(34,350),(50,318),(72,294),
 (150,310),(240,340),(300,365),(350,400),(390,450),(410,500),(408,528),(330,542),(220,548),(120,545),(70,540)]

hood = [(72,294),(110,264),(150,248),(180,240),(330,246),(470,252),(478,262),(440,282),(360,300),(290,330),(240,340),(150,310)]

lower_side = [(578,492),(574,470),(590,462),(700,430),(826,390),(846,402),(842,440),(760,458),(660,476)]

windshield = [(182,242),(250,190),(310,152),(370,130),(430,120),(500,116),(596,118),(572,150),(540,190),(506,232),(488,254),(400,252),(300,248)]
sidewin = [(536,268),(552,232),(574,196),(600,140),(640,125),(710,120),(790,128),(850,145),(864,160),(866,214),(800,232),(700,258),(620,280),(580,292),(548,282)]

grille = poly_round([(60,330),(150,336),(242,347),(248,356),(240,366),(150,360),(64,353),(58,342)],5)
lower_grille = cr([(46,384),(130,388),(214,397),(222,404),(216,440),(208,462),(150,468),(98,466),(56,454),(48,430)])
intake = cr([(46,476),(140,482),(228,490),(232,508),(226,524),(150,520),(70,508),(48,496)])
fog = cr([(272,500),(292,474),(336,456),(388,446),(392,480),(386,512),(340,522),(296,524)])
headlight = cr([(244,408),(262,378),(296,350),(350,312),(420,286),(482,268),(474,292),(450,318),(404,352),(352,386),(300,402)])
farlight = cr([(36,372),(36,338),(48,312),(64,300),(58,330),(50,360),(44,380)])
mirror = cr([(606,262),(614,242),(632,230),(656,228),(674,236),(684,252),(680,262),(646,266)])
mirror_base = poly_round([(536,268),(548,244),(604,236),(606,262),(580,292)],6)
tail = cr([(904,212),(916,220),(926,246),(924,262),(916,250),(908,232)])

def wheel(cx,cy,rx,ry,uid):
    s=[]
    s.append(f'<g transform="translate({cx} {cy}) scale({rx/100:.3f} {ry/100:.3f})">')
    s.append('<circle r="100" fill="url(#tire)"/>')
    s.append('<circle r="92" fill="none" stroke="#1d232b" stroke-width="3"/>')
    s.append('<circle r="66" fill="#0b0e12"/>')
    s.append('<circle r="40" fill="url(#disc)"/>')
    s.append('<path d="M 16 -36 A 40 40 0 0 1 34 -20 L 28 -14 A 32 32 0 0 0 14 -28 Z" fill="#7a2a24"/>')
    spokes=[]
    for i in range(5):
        a=-90+i*72
        for off in (-8,8):
            spokes.append(f'<path d="M -4.5 -14 L 4.5 -14 L 8 -63 Q 0 -65 -8 -63 Z" transform="rotate({a+off})" fill="url(#alloy)" stroke="#5d6772" stroke-width="0.6"/>')
    s+=spokes
    s.append('<circle r="64" fill="none" stroke="url(#alloy)" stroke-width="5"/>')
    s.append('<circle r="66.5" fill="none" stroke="#5d6772" stroke-width="0.8"/>')
    s.append('<circle r="16" fill="url(#alloy)" stroke="#6b7580" stroke-width="0.8"/>')
    s.append('<circle r="6" fill="#2a3038"/>')
    # sidewall highlight
    s.append('<path d="M -78 -40 A 88 88 0 0 1 -20 -86" fill="none" stroke="#3a434e" stroke-width="5" stroke-linecap="round" opacity="0.8"/>')
    s.append('</g>')
    return "\n".join(s)

svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="960" height="590" viewBox="0 20 960 590">
<defs>
 <linearGradient id="bodyG" x1="0" y1="100" x2="0" y2="560" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#ffffff"/><stop offset="0.45" stop-color="#eef2f6"/><stop offset="0.75" stop-color="#d3dae2"/><stop offset="1" stop-color="#a9b3be"/>
 </linearGradient>
 <linearGradient id="fasciaG" x1="0" y1="290" x2="0" y2="550" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#7f8fa3" stop-opacity="0.05"/><stop offset="0.6" stop-color="#6b7b8f" stop-opacity="0.22"/><stop offset="1" stop-color="#4a5868" stop-opacity="0.45"/>
 </linearGradient>
 <linearGradient id="sideLowG" x1="0" y1="390" x2="0" y2="495" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#5c6b7c" stop-opacity="0.10"/><stop offset="1" stop-color="#3f4b59" stop-opacity="0.45"/>
 </linearGradient>
 <linearGradient id="glassG" x1="0" y1="110" x2="0" y2="300" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#3b4a5a"/><stop offset="0.35" stop-color="#18212b"/><stop offset="1" stop-color="#070a0e"/>
 </linearGradient>
 <linearGradient id="hlG" x1="0" y1="270" x2="0" y2="410" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#f4f8fb"/><stop offset="0.5" stop-color="#c3ccd5"/><stop offset="1" stop-color="#8a96a3"/>
 </linearGradient>
 <linearGradient id="mirrorG" x1="0" y1="226" x2="0" y2="268" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#b8c2cc"/>
 </linearGradient>
 <linearGradient id="bezel" x1="0" y1="0" x2="1" y2="1">
  <stop offset="0" stop-color="#eef2f5"/><stop offset="0.45" stop-color="#7d8894"/><stop offset="1" stop-color="#d9dfe5"/>
 </linearGradient>
 <radialGradient id="lensG" cx="0.4" cy="0.35" r="0.7">
  <stop offset="0" stop-color="#dfe9f2"/><stop offset="0.55" stop-color="#7f8e9d"/><stop offset="1" stop-color="#2c3540"/>
 </radialGradient>
 <radialGradient id="tire"><stop offset="0.6" stop-color="#14181d"/><stop offset="0.93" stop-color="#0a0c10"/><stop offset="1" stop-color="#040506"/></radialGradient>
 <radialGradient id="disc"><stop offset="0" stop-color="#4b525a"/><stop offset="1" stop-color="#262b31"/></radialGradient>
 <linearGradient id="alloy" x1="-60" y1="-60" x2="60" y2="60" gradientUnits="userSpaceOnUse">
  <stop offset="0" stop-color="#f6f8fa"/><stop offset="0.5" stop-color="#c3cbd3"/><stop offset="1" stop-color="#8d98a3"/>
 </linearGradient>
 <linearGradient id="chrome" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#ffffff"/><stop offset="0.5" stop-color="#9aa5b0"/><stop offset="1" stop-color="#e3e8ed"/>
 </linearGradient>
 <linearGradient id="gold" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#f3d27a"/><stop offset="0.5" stop-color="#c99a2e"/><stop offset="1" stop-color="#e8bf55"/>
 </linearGradient>
 <pattern id="mesh" width="10" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(3)">
  <rect width="10" height="7" fill="#07090c"/><path d="M0 3.5 L5 0 L10 3.5 L5 7 Z" fill="#161b21"/>
 </pattern>
 <filter id="blur6" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="6"/></filter>
 <filter id="blur14" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="14"/></filter>
 <filter id="blur2"><feGaussianBlur stdDeviation="1.6"/></filter>
 <clipPath id="bodyClip"><path d="{cr(body)}"/></clipPath>
 <clipPath id="wsClip"><path d="{cr(windshield)}"/></clipPath>
 <clipPath id="swClip"><path d="{cr(sidewin)}"/></clipPath>
 <clipPath id="hlClip"><path d="{headlight}"/></clipPath>
</defs>

<!-- ground shadow -->
<ellipse cx="500" cy="548" rx="470" ry="44" fill="#000" opacity="0.75" filter="url(#blur14)"/>
<ellipse cx="490" cy="596" rx="80" ry="12" fill="#000" opacity="0.8" filter="url(#blur6)"/>
<ellipse cx="900" cy="508" rx="52" ry="9" fill="#000" opacity="0.8" filter="url(#blur6)"/>

<!-- rear wheel (behind body) -->
{wheel(*RW,'r')}

<!-- body -->
<path d="{cr(body)}" fill="url(#bodyG)"/>
<g clip-path="url(#bodyClip)">
 <path d="{cr(fascia)}" fill="url(#fasciaG)"/>
 <path d="{cr(lower_side)}" fill="url(#sideLowG)"/>
 <!-- wheel-arch inner shadows -->
 <ellipse cx="{FW[0]}" cy="{FW[1]-6}" rx="{FW[2]+10}" ry="{FW[3]+12}" fill="#1a2028" opacity="0.55" filter="url(#blur6)"/>
 <ellipse cx="{RW[0]}" cy="{RW[1]-4}" rx="{RW[2]+8}" ry="{RW[3]+10}" fill="#1a2028" opacity="0.55" filter="url(#blur6)"/>
 <!-- hood and shoulder highlights -->
 <path d="{cr(hood)}" fill="#ffffff" opacity="0.85"/>
 <path d="M 120 282 C 220 262 360 262 470 262 C 380 286 250 300 150 300 Z" fill="#ffffff" opacity="0.9" filter="url(#blur6)"/>
 <path d="M 580 300 C 680 276 800 248 880 230 L 884 250 C 800 270 690 300 590 330 Z" fill="#ffffff" opacity="0.7" filter="url(#blur6)"/>
 <!-- roof highlight -->
 <path d="M 420 116 C 560 104 720 106 840 128 L 836 136 C 720 118 560 116 430 124 Z" fill="#ffffff" opacity="0.9" filter="url(#blur2)"/>
 <!-- shoulder crease shadow under window line -->
 <path d="M 548 300 C 660 274 780 246 900 226" fill="none" stroke="#8d99a6" stroke-width="2" opacity="0.6" filter="url(#blur2)"/>
 <!-- lower door crease -->
 <path d="M 590 462 C 680 436 760 410 826 390" fill="none" stroke="#5b6876" stroke-width="3" opacity="0.55" filter="url(#blur2)"/>
 <path d="M 592 470 C 680 444 760 418 830 398" fill="none" stroke="#ffffff" stroke-width="2" opacity="0.7"/>
 <!-- front fender / bumper soft shading -->
 <path d="M 300 365 C 360 380 420 400 450 440" fill="none" stroke="#7a8796" stroke-width="10" opacity="0.25" filter="url(#blur6)"/>
</g>
<path d="{cr(body)}" fill="none" stroke="#6f7c8a" stroke-width="1.2" opacity="0.7"/>

<!-- glass -->
<path d="{cr(windshield)}" fill="url(#glassG)"/>
<path d="{cr(sidewin)}" fill="url(#glassG)"/>
<g clip-path="url(#wsClip)">
 <path d="M 380 250 C 380 200 420 175 470 175 C 520 175 540 210 540 250 Z" fill="#26303b" opacity="0.8"/>
 <path d="M 240 250 C 245 210 280 190 320 190 C 360 190 380 215 380 250 Z" fill="#202831" opacity="0.8"/>
 <path d="M 290 120 L 360 120 L 270 260 L 200 260 Z" fill="#ffffff" opacity="0.10"/>
 <path d="M 400 115 L 425 115 L 335 260 L 310 260 Z" fill="#ffffff" opacity="0.06"/>
</g>
<g clip-path="url(#swClip)">
 <path d="M 690 270 C 690 210 720 185 760 185 C 800 185 820 210 822 240 L 822 270 Z" fill="#25303a" opacity="0.8"/>
 <path d="M 630 110 L 690 110 L 630 300 L 570 300 Z" fill="#ffffff" opacity="0.07"/>
 <rect x="736" y="110" width="16" height="200" fill="#0a0d11" transform="rotate(2 744 200)"/>
</g>
<path d="{cr(windshield)}" fill="none" stroke="#0a0d11" stroke-width="2.5"/>
<path d="{cr(sidewin)}" fill="none" stroke="#0a0d11" stroke-width="2.5"/>
<!-- wiper -->
<path d="M 200 244 C 260 238 330 236 400 240" fill="none" stroke="#0d1014" stroke-width="3" stroke-linecap="round"/>

<!-- mirror -->
<path d="{mirror_base}" fill="#0b0e12"/>
<path d="{mirror}" fill="url(#mirrorG)" stroke="#8d98a3" stroke-width="0.8"/>

<!-- front trim -->
<path d="{grille}" fill="url(#mesh)" stroke="url(#chrome)" stroke-width="2.4"/>
<path d="{lower_grille}" fill="url(#mesh)" stroke="#2a3038" stroke-width="1.5"/>
<path d="{intake}" fill="#090b0e"/>
<path d="M 52 486 C 120 492 180 497 230 500" fill="none" stroke="#c9d1d9" stroke-width="3" stroke-linecap="round"/>
<path d="M 56 500 C 120 506 180 511 228 514" fill="none" stroke="#9aa5b0" stroke-width="2.5" stroke-linecap="round"/>
<path d="{fog}" fill="#090b0e"/>
<ellipse cx="356" cy="490" rx="15" ry="11" fill="url(#hlG)" transform="rotate(-18 356 490)"/>
<ellipse cx="356" cy="490" rx="7" ry="5" fill="#ffffff" transform="rotate(-18 356 490)"/>
<!-- bowtie -->
<g transform="translate(124 376) rotate(2)">
 <path d="M -30 -4 L -9 -5 L -7 -12 L 7 -12 L 5 -5 L 29 -3 L 25 7 L 5 8 L 3 15 L -10 15 L -8 8 L -32 7 Z" fill="url(#gold)" stroke="url(#chrome)" stroke-width="2"/>
</g>
<!-- far headlight -->
<path d="{farlight}" fill="url(#hlG)" stroke="#5f6b78" stroke-width="1"/>

<!-- headlight -->
<path d="{headlight}" fill="url(#hlG)"/>
<g clip-path="url(#hlClip)">
 <path d="M 240 410 C 300 390 380 352 486 270 L 486 300 C 400 360 320 400 250 418 Z" fill="#59636e" opacity="0.5"/>
{lens(324,370,30,22)}
{lens(392,326,22,16)}
 <path d="M 412 318 C 430 306 450 294 470 284 L 466 296 C 448 306 430 316 414 326 Z" fill="#f0a63a"/>
</g>
<path d="{headlight}" fill="none" stroke="#2b333c" stroke-width="2"/>

<!-- panel lines -->
<g fill="none" stroke="#56636f" stroke-width="1.4" stroke-linecap="round" opacity="0.8">
 <path d="M 566 292 C 568 360 572 430 576 486"/>
 <path d="M 760 238 C 762 300 762 380 758 452"/>
 <path d="M 864 218 C 872 280 868 350 852 410"/>
 <path d="M 482 268 C 500 300 520 340 540 392"/>
 <path d="M 96 278 C 200 268 340 264 470 262"/>
</g>
<path d="M 98 282 C 200 272 340 268 470 266" fill="none" stroke="#ffffff" stroke-width="1.5" opacity="0.8"/>
<!-- door handles -->
<path d="M 720 300 C 724 293 748 290 754 294 C 756 298 754 302 750 303 C 740 304 728 305 722 305 C 719 304 719 302 720 300 Z" fill="url(#mirrorG)" stroke="#7d8894" stroke-width="0.9"/><path d="M 716 296 C 718 291 722 289 728 289" fill="none" stroke="#9aa5b0" stroke-width="1"/>
<path d="M 838 276 L 852 274 L 852 282 L 838 284 Z" fill="#c3ccd5" stroke="#6f7b87" stroke-width="1"/>

<!-- tail light -->
<path d="{tail}" fill="#b3161d" stroke="#5c0b0f" stroke-width="1"/>

<!-- antenna -->
<path d="M 470 124 L 522 30" stroke="#13171c" stroke-width="2.6" stroke-linecap="round"/>
<path d="M 460 128 C 462 118 470 110 480 108 L 484 116 Z" fill="#13171c"/>

<!-- front wheel -->
{wheel(*FW,'f')}
</svg>'''
open('spark.svg','w').write(svg)
open('dims.txt','w').write(f"headlight={headlight}\n")
