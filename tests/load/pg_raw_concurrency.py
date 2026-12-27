import psycopg2, time, threading, statistics, random
DSN = "host=127.0.0.1 dbname=cttest user=postgres password=ctpass"
def worker(ops, wlat, rlat, errs):
    try:
        conn = psycopg2.connect(DSN); conn.autocommit = True; cur = conn.cursor()
    except Exception: errs.append(1); return
    for _ in range(ops):
        # mixed: 1 write + 1 read per iteration (real cashier-ish mix)
        t=time.perf_counter()
        try:
            cur.execute("INSERT INTO invoices(shop_id,total,day,issued_at) VALUES(%s,%s,%s,%s)",
                        (1, random.randint(1000,20000), "2026-12-26", int(time.time()*1000)))
            wlat.append((time.perf_counter()-t)*1000)
        except Exception: errs.append(1)
        t=time.perf_counter()
        try:
            cur.execute("SELECT COALESCE(SUM(total),0) FROM invoices WHERE shop_id=1 AND day='2026-12-26'")
            cur.fetchone(); rlat.append((time.perf_counter()-t)*1000)
        except Exception: errs.append(1)
    conn.close()
def run(conc, per):
    wlat=[]; rlat=[]; errs=[]; ths=[]
    start=time.perf_counter()
    for _ in range(conc):
        th=threading.Thread(target=worker,args=(per,wlat,rlat,errs)); th.start(); ths.append(th)
    for th in ths: th.join()
    dur=time.perf_counter()-start
    total_ops=(len(wlat)+len(rlat))
    thr=total_ops/dur if dur else 0
    def p(x,q): x=sorted(x); return x[int(len(x)*q)] if x else 0
    print(f"devices={conc:3d} | {thr:7.0f} ops/s | writes p50={p(wlat,.5):5.1f}ms p95={p(wlat,.95):6.1f}ms | reads p50={p(rlat,.5):5.1f}ms p95={p(rlat,.95):6.1f}ms | err={len(errs)}")
for c in [10,20,50,100]:
    run(c, 30)
import psycopg2
conn=psycopg2.connect(DSN); cur=conn.cursor(); cur.execute("SELECT COUNT(*) FROM invoices"); print("total rows written:", cur.fetchone()[0]); conn.close()
