import time,subprocess as sp,sys,csv,ctypes as c
lib=c.CDLL('/usr/lib/libSystem.B.dylib')
scale=(c.c_uint32*2)()
lib.mach_timebase_info(c.byref(scale))
def pid(name):
    p=sp.run(['pgrep','-x',name],capture_output=True,text=True)
    return int(p.stdout.strip() or 0)
server=pid('WindowServer')
daemon=pid('com.bjango.istatmenus.daemon')
helper=pid('iStat Menus Helper')
assert server and daemon and helper
air=pid('AirStats')
menu=pid('iStat Menus Menubar')
assert (bool(air),bool(menu))=={'istat':(False,True),'neither':(False,False),'air':(True,False)}[sys.argv[1]]
def clock(p):
    if not p:return 0
    r=(c.c_uint64*20)()
    assert lib.proc_pid_rusage(p,2,c.byref(r))==0
    return (r[2]+r[3])*scale[0]/scale[1]/1e9
def sample():
    cpu={}
    for line in sp.check_output(['ps','-p',f'{server},{daemon},{helper}','-o','pid=,time='],text=True).splitlines():
        p,t=line.split()
        s=0
        for v in t.split(':'):s=s*60+float(v)
        cpu[int(p)]=s
    return time.monotonic(),clock(air or menu),cpu[server],cpu[daemon],cpu[helper]
out=csv.writer(sys.stdout)
out.writerow(['elapsed','status_cpu_s','windowserver_cpu_s','daemon_cpu_s','helper_cpu_s'])
initial=sample()
for i in range(1,21):
    time.sleep(max(0,initial[0]+3*i-time.monotonic()))
    assert pid('AirStats')==air and pid('iStat Menus Menubar')==menu, 'Menu process changed during measurement'
    out.writerow([round(x-y,7) for x,y in zip(sample(),initial)])
    sys.stdout.flush()
assert pid('AirStats')==air and pid('iStat Menus Menubar')==menu
