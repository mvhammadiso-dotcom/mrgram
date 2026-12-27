import json, os, random, subprocess, time, urllib.request
from PIL import Image, ImageDraw
from telefon import *

B = 'http://127.0.0.1:8392'
env = dict(os.environ, DATA_DIR='/tmp/mgdata', PORT='8392')
subprocess.Popen(['node', '--no-warnings', 'src/index.js'], cwd='server', env=env, stdout=open('/tmp/mg.log', 'w'), stderr=subprocess.STDOUT)
time.sleep(4)


def api(m, path, tok=None, body=None, ct='application/json'):
    data = body if isinstance(body, bytes) else json.dumps(body or {}).encode() if m != 'GET' else None
    h = {'Content-Type': ct, **({'Authorization': 'Bearer ' + tok} if tok else {})}
    try:
        return json.load(urllib.request.urlopen(urllib.request.Request(B + path, method=m, data=data, headers=h), timeout=30))
    except urllib.error.HTTPError as e:
        print(m, path, e.code, e.read()[:200])
        return {}


PAL = [((255, 154, 90), (255, 94, 122), (91, 42, 134)), ((143, 211, 244), (74, 143, 224), (18, 58, 107)), ((249, 217, 118), (243, 159, 134), (122, 59, 105)),
       ((168, 230, 207), (63, 167, 150), (13, 59, 62)), ((201, 182, 255), (122, 107, 219), (36, 27, 94)), ((255, 209, 220), (232, 143, 176), (90, 42, 82))]


def art(tok, seed, w=1080, h=1350):
    """Namuna rasm: chizilgan tog' manzarasi (birovning surati emas)."""
    import io, math
    rnd = random.Random(seed)
    lo, hi, ink = PAL[seed % 6]
    im = Image.new('RGB', (w, h))
    d = ImageDraw.Draw(im)
    mix = lambda a, b, t: tuple(int(x + (y - x) * t) for x, y in zip(a, b))
    for y in range(h):
        d.line([(0, y), (w, y)], fill=mix(hi, lo, min(1, y / h / .65)))
    cx, cy, r = w * rnd.uniform(.25, .75), h * rnd.uniform(.25, .4), w * .1
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=mix(lo, (255, 255, 255), .6))
    for k in range(5):
        a, f, m = rnd.uniform(0, 6), rnd.uniform(1.5, 4.5), h * (.1 - k * .012)
        pts = [(x, h * (.45 + k * .12) + math.sin(a + x / w * f * 3) * m + math.sin(a * 2 + x / w * f * 9) * m * .3) for x in range(0, w + 6, 6)]
        d.polygon([(0, h), *pts, (w, h)], fill=mix(lo, ink, .4 + k * .15))
    b = io.BytesIO()
    im.save(b, 'JPEG', quality=90)
    return api('POST', '/api/media', tok, b.getvalue(), 'image/jpeg')['url']


us = []
for n, (u, name) in enumerate([('namuna.dilnoza', 'Dilnoza'), ('namuna.jasur', 'Jasur'), ('namuna.malika', 'Malika'), ('namuna.bekzod', 'Bekzod'), ('namuna.sevara', 'Sevara')]):
    r = api('POST', '/api/auth/register', None, dict(username=u, name=name, email=u + '@example.com', password='demo12345', birthday='2000-01-01'))
    t = r['token']
    api('PATCH', '/api/auth/me', t, dict(avatar=art(t, n + 1, 400, 400), bio=['Tog‘lar va yo‘llar', 'Fotograf', 'Dizayner', 'Sayohat', 'Rassom'][n]))
    us.append((t, u, r['user']['id']))
for a in us:
    for b in us:
        if a != b:
            api('POST', f'/api/users/{b[1]}/follow', a[0])
cap = ['Tong otishi bilan yo‘lga chiqdik #sayohat', 'Bugungi ko‘rinish', 'Yozgi kechlar', 'Ko‘l bo‘yida bir kun', 'Yangi ishim, fikringiz?']
ids = []
for i in range(15):
    t = us[[1, 2, 0, 3, 4][i % 5]][0]
    p = api('POST', '/api/posts', t, dict(caption=cap[i % 5], location=['Chimyon', 'Charvak', 'Samarqand', 'Buxoro', 'Toshkent'][i % 5],
                                        media=[dict(url=art(t, i * 7 + 2), kind='image', w=1080, h=1350)]))['post']['id']
    ids.append(p)
    for x in us[:2 + i % 4]:
        api('POST', f'/api/posts/{p}/like', x[0])
    api('POST', f'/api/posts/{p}/comments', us[(i + 1) % 5][0], dict(text='Juda chiroyli!'))
for i in range(1, 5):
    api('POST', '/api/stories', us[i][0], dict(url=art(us[i][0], i * 5, 1080, 1920), kind='image'))


def dm(i, msgs):
    c = api('POST', f'/api/dm/direct/{us[i][2]}', us[0][0])
    c = (c.get('conversation') or c)['id']
    api('POST', f'/api/dm/{c}/accept', us[0][0])
    for who, body in msgs:
        api('POST', f'/api/dm/{c}/messages', us[who][0], body)


T = lambda s: dict(kind='text', text=s)
dm(4, [(4, T('Salom!'))])
dm(3, [(3, T('Rasmlar uchun rahmat'))])
dm(2, [(2, T('Yangi dizayn tayyor')), (2, T('Ertaga ko‘rsataman'))])
dm(1, [(1, T('Salom! Dam olish kuni toqqa chiqamizmi?')), (0, T('Zo‘r fikr! Qayerga?')), (1, T('Chimyonga. Soat 8 da yo‘lga chiqamiz')),
       (0, T('Kelishdik')), (1, dict(kind='post', postId=ids[0])), (1, T('Mana bu yerga boramiz'))])

PKG = begin('uz.mrgram.mrgram', 'ilova.apk')
start(wait=8)
sh('am', 'force-stop', PKG)
# namuna hisob bilan kirilgan holat
xml = ("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n"
       f'<string name="flutter.token">{us[0][0]}</string>\n<string name="flutter.lang">uz</string>\n<boolean name="flutter.verify_prompt_off_{us[0][2]}" value="true" />\n</map>\n')
open('/tmp/p.xml', 'w').write(xml)
put('/tmp/p.xml', f'/data/data/{PKG}/shared_prefs/FlutterSharedPreferences.xml')
start(wait=15)
shot('01-yangilandi')
for _ in range(3):  # yangilanish xabari, keyin ruxsatlar oynasi
    if not tap('Davom etiş', tries=3, wait=5):
        break
tap('Boşqa körsatmaslik', 'Keyinroq', 'Hozir emas', tries=2, wait=3)
shot('02-lenta')
at(208 / 412, 850 / 892, 5)
shot('03-xabarlar')
at(.45, 279 / 892, 5)
shot('04-suhbat')
back(3)
at(288 / 412, 850 / 892, 5)
shot('05-profil')
try:
    at(370 / 412, 850 / 892, 5)
    shot('06-qidiruv')
except (Exception, SystemExit) as e:  # emulator oxirida o'chib qolsa, olingan rasmlar baribir saqlanadi
    print('oxirgi rasm olinmadi:', str(e)[:200])
