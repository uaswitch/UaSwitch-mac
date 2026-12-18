import random, sys
import os
random.seed(int(os.environ.get("SEED","1")))
def hx(s):
    b = s.encode('utf-16-le')
    return ''.join('%04x' % int.from_bytes(b[i:i+2], 'little') for i in range(0, len(b), 2))
ua_l="абвгґдеєжзиіїйклмнопрстуфхцчшщьюя"
ua=ua_l+ua_l.upper()
other="ыэъёЫЭЪЁabcXYZßǆǅǄİıſ ᾳ ǰ"
aps="'’ʼ`"
punct=" \t\n\u00a0\u202f\u2009-«\"(),.;:!?0123456789٣٤²½"
emoji=["😀","𝒜","𐐨","𐐀","𐒰","𐲀","𞤀","\u0301","\u200b"]
hand=["Шевченко Олександр","Згурський","Зґрунтуватися","Єнакієве Їжак Йосип Юрій Яна","ЄВРОПА","М'ЯСО","м'ясо","Дем'ян","ЗГОРДИ","зГорда","ЗГ","Зг","мʼясо","м`ясо","олександр-іван","«привіт» (світ)","ЗНАЄ","Ьо","ь","ЇЇ","ЙЙ","абв123 гд","Привіт, Світе!","ПРИВІТ'","'привіт","’Ян","hello world","Hello World","HELLO","hello","ǆ","ǅ","ǄǄ","ß","ẞ","İI","ıi","ſ","ᾳ","ᾼ","ǰ","123","","   ","-","\n","a-b c(d)e\"f","Це Є ЇЇ"]
amts=["1250,50","1 250.5 грн","₴1250","0","0,00","1","2","5","11","12","14","21","22","25","100","101","111","112","200","1000","1001","2000","5000","11000","12000","21000","1000000","2000000","1000000000","1000000000000","999999999999999","1000000000000000","1 000 000","1'000'000","1’000’000","1 000","12 34","1 2345","1,234","1,5","1,05","1.5","1.50","1.505","1,","1.","-5","+5","abc","","  ","грн","1250 грн.","1250 ГРН","1250 Гривень","1250 uah","UAH 1250","1250uah","1 250,00 ₴","1\u00a0250,50","1\u202f250,50","1 250,50","1250,50 грн.","грн. 5","5 гривня","5 гривні","1 250 грн 50","٣٤٥","5,٣","١٢٣ ٤٥٦","1250,50 грн грн","\t1250,50\n","1250\n","1 \n250","0,5","0,05","00","007","1 000 000 000,99","1 000 000 000 000,01","15,9","3.1","2,2","1250,5 uah","№5","1e5","5 ₴ ₴","₴₴","5грн","5 грн.5"]
cases=list(hand)+amts
def rnd(alpha,n): return ''.join(random.choice(alpha) for _ in range(n))
for _ in range(60000):
    k=random.random()
    if k<.35: s=rnd(ua+aps+" -'",random.randint(0,12))
    elif k<.5: s=rnd(ua+other+aps+punct,random.randint(0,14))
    elif k<.6: s=''.join(random.choice([ua,other,aps,punct,''.join(emoji)])[0:0]+random.choice(list(ua+other+aps+punct)+emoji) for _ in range(random.randint(0,10)))
    else:
        # сума: склад
        parts=[]
        if random.random()<.2: parts.append(random.choice([" ","\u00a0","\u202f","₴","грн","UAH","\t"]))
        n=random.choice([random.randint(0,12),random.randint(0,999),random.randint(0,10**6),random.randint(0,10**15),random.randint(0,10**17)])
        digs=str(n); sepc=random.choice([" ","'","’","\u00a0","\u202f",""," "])
        if random.random()<.5 and sepc:
            g=[];d=digs
            while len(d)>3: g.insert(0,d[-3:]); d=d[:-3]
            g.insert(0,d); digs=sepc.join(g)
        parts.append(digs)
        if random.random()<.5: parts.append(random.choice([",","."])+random.choice(["5","05","50","99","123","","0","٣"]))
        parts.append(random.choice(["","", " грн"," грн."," Грн","uah"," UAH"," ₴","₴"," гривень","гривня"," гривні"," \t","\n"," x","  грн  "]))
        s=''.join(parts)
        if random.random()<.1: s=s[:random.randint(0,len(s))]
    cases.append(s)
open(sys.argv[1],'w').write('\n'.join(hx(c) for c in cases)+'\n')
print(len(cases))
