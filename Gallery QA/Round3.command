#!/Library/Frameworks/Python.framework/Versions/3.14/bin/python3
"""Local Gallery test for one USB-connected Nova 2 Power."""
from pathlib import Path
from PIL import Image
import datetime, io, re, secrets, subprocess, time

ADB='/opt/homebrew/bin/adb'
import os
# Default to the only USB phone. Set ANDROID_SERIAL when several are connected.
target=['-s',os.environ['ANDROID_SERIAL']] if os.environ.get('ANDROID_SERIAL') else ['-d']

pkg=''
def note(s):
    print(s,flush=True)
    with report.open('a') as f: print(s,file=f)
def adb(*args,binary=False,timeout=18):
    r=subprocess.run([ADB,*target,*args],capture_output=True,timeout=timeout)
    if r.returncode:
        msg=r.stderr.decode(errors='replace')
        if 'unauthorized' in msg: raise RuntimeError('USB debugging needs approval on the phone. Approve this Mac and run again.')
        action=(' '.join(args[1].split()[:2]) if args[0]=='shell' else args[0])
        detail=msg.strip() or (r.stdout.decode(errors='replace').strip() if not binary else '')
        raise RuntimeError(action+' exited '+str(r.returncode)+' — '+(detail.splitlines() or ['no diagnostic'])[0][:180])
    return r.stdout if binary else r.stdout.decode(errors='replace').strip()
def sh(s): return adb('shell',s)
def foreground():
    for _ in range(4):
        t=sh("dumpsys window | grep -m1 'mCurrentFocus=' || true")
        if '/' in t:break
        time.sleep(.35)
    m=re.search(r'\s([A-Za-z0-9_.]+)/',t)
    return m[1] if m else ''
def guard():
    if foreground()!=pkg: raise RuntimeError('Gallery lost focus. Check for a lock screen, permission prompt or app crash.')
def screenshot():
    guard()
    return Image.open(io.BytesIO(adb('exec-out','screencap','-p',binary=True))).convert('RGB')
def key(k):
    guard()
    sh('input keyevent '+k)
    time.sleep(.8)
def tap(x,y):
    guard()
    sh('input tap %d %d'%(x,y))
    time.sleep(.8)
def launch(comp):
    t=sh('am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n '+comp)
    time.sleep(1)
    guard()
    if 'Error:' in t: raise RuntimeError('Launcher activity returned an error.')
    ms=re.search(r'TotalTime:\s*(\d+)',t)
    note('Setup  Launcher returned to Gallery'+(' in '+ms[1]+' ms' if ms else '')+' (warm launch).')

import shlex,urllib.parse,collections
from PIL import ImageOps
root=Path(__file__).resolve().parent
samples=root/'Samples'
report=root/('Results Round 3 '+datetime.datetime.now().strftime('%Y-%m-%d %H-%M-%S')+'.txt')
issues=report.with_name(report.name.replace('Results','Issues'))
colors4=[(215,47,69),(19,164,94),(36,104,223),(236,172,31)]
environment=''
totals=collections.Counter()
faults=collections.defaultdict(list)
seen=set()
def result(kind,detail):
    totals[kind]+=1
    note(kind+'  '+detail)
import numpy as np
import cv2
from itertools import product
def card(frame,detail=False):
    # Group adjoining patches only. Other thumbnails may contain any of the same colors.
    w,h=frame.size
    rgb=np.asarray(frame.resize((360,round(h*360/w))))
    boxes=[]
    count=[]
    for col in colors4:
        ref=np.array(col,dtype=np.int16)
        mask=cv2.inRange(rgb,np.maximum(0,ref-42).astype('uint8'),np.minimum(255,ref+42).astype('uint8'))
        mask=cv2.morphologyEx(mask,cv2.MORPH_OPEN,np.ones((3,3),np.uint8))
        _,_,stats,_=cv2.connectedComponentsWithStats(mask,connectivity=4)
        options=[]
        for a,b,dx,dy,area in stats[1:].tolist():
            if min(dx,dy)<7 or area<75 or area<dx*dy*.43:continue
            options.append((area,a,b,dx,dy,a+dx*.5,b+dy*.5))
        count.append(len(options))
        boxes.append(sorted(options,key=lambda o:(o[0]/(o[3]*o[4])>.88,o[0]),reverse=True)[:36])
    best=None
    def neighbors():
        for red in boxes[0]:
            _,_,_,rw,rh,rx,ry=red
            nearby=[[b for b in row if .49*rw<=b[3]<=2.04*rw and .49*rh<=b[4]<=2.04*rh and abs(b[5]-rx)<rw*1.65 and abs(b[6]-ry)<rh*1.65] for row in boxes[1:]]
            if all(nearby):
                for other in product(*nearby):yield (red,)+other
    for group in neighbors():
        areas,xs,ys,widths,heights,cx,cy=zip(*group)
        if min(areas)<max(areas)*.23 or min(widths)<max(widths)*.49 or min(heights)<max(heights)*.49:continue
        x=sum(cx)/4
        y=sum(cy)/4
        if not .07*len(rgb)<y<.92*len(rgb):continue
        positions=[(b>y,a>x) for a,b in zip(cx,cy)]
        if len(set(positions))<4:continue
        if any(not (.27*dx<=abs(a-x)<=.91*dx and .27*dy<=abs(b-y)<=.91*dy) for a,b,dx,dy in zip(cx,cy,widths,heights)):continue
        width=max(a+d for a,d in zip(xs,widths))-min(xs)
        height=max(a+d for a,d in zip(ys,heights))-min(ys)
        if sum(areas)<width*height*.54:continue
        if width>210 or height>218:
            if abs(x-180)>36 or not .17*len(rgb)<y<.83*len(rgb):continue
            kind='viewer'
        elif width>=25 and height>=19:kind='grid'
        else:continue
        order=''.join(map(str,sorted(range(4),key=positions.__getitem__)))
        found=(sum(areas),kind,(round(x*w/360),round(y*w/360)),order)
        if best is None or found[0]>best[0]:best=found
    if detail:note('Screen %d x %d. Color regions %s. Sample %s.'%(w,h,count,best[1] if best else 'not located'))
    return best
def thumbnail(frame,details=False):
    hit=card(frame)
    if hit and hit[1]=='grid':return (hit[2],hit[3]) if details else hit[2]
def detect(frame):
    hit=card(frame)
    return hit[3] if hit and hit[1]=='viewer' else None
class CancelTest(Exception):pass
def event_lines():
    s=sh('logcat -b events -d -v epoch -t 300 am_crash:I am_anr:I "*:S"')
    return {v for v in s.splitlines() if ('am_crash' in v or 'am_anr' in v) and re.search(r'[,\[]'+re.escape(pkg)+r'[,\]]',v)}
def events(name):
    global seen
    now=event_lines()
    for line in sorted(now-seen):
        kind='crash' if 'am_crash' in line else 'ANR'
        result('EVENT',name+' — Android logged a Gallery '+kind+' at '+line.split()[0])
        faults[(name,kind)].append(line.split()[0])
    seen.update(now)
def form(name,actual,expected,steps,occurrence,comment):
    s='\n'.join(['Issue Description',actual+'\n'+environment,'','Expected Result',expected,'','Steps to Reproduce',steps,'','Issue Occurrence',occurrence,'','Evidence Link','Pending user reproduction and upload','','Evidence Comment',comment,'','-'*48,''])
    with issues.open('a') as f:print(s,file=f)
def scan(p):
    sh('am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d '+shlex.quote('file://'+urllib.parse.quote(p)))
from PIL import ImageDraw,ImageFont
import tempfile,hashlib
from contextlib import contextmanager
TAG='com.nxtquantum.gallery'
class End(Exception): pass
def ask(prompt,keys):
    while True:
        ans=input(prompt+' ').strip().upper()
        if ans=='Q':raise End
        if ans in keys:return ans
def answer():
    return ask('P passed / F failed / S unavailable or unsure / Q finish',['P','F','S'])
def verify_event(title):
    events(title)
    if faults:
        if not globals().get('event_drafted'):
            globals()['event_drafted']=True
            form(title,'Android recorded a Gallery crash or freeze during '+title+'. Verify the trigger manually.','Gallery should remain responsive.','1. Open Gallery.\n2. Repeat the last reported action for '+title+'.\n3. Observe whether Gallery stops responding or closes.', 'System event observed. Repeatability pending.', 'Record the action and any system message that follows.')
        raise RuntimeError('Android reported a Gallery crash or freeze. Review the last recorded operation.')
@contextmanager
def place(source):
    phone=folder+'/'+source.name
    expected=hashlib.sha256(source.read_bytes()).hexdigest()
    try:
        adb('push',str(source),phone)
        sh('touch '+phone)
        scan(phone)
        time.sleep(.8)
        yield phone
    finally:
        try:
            value=sh('if [ -f '+phone+' ]; then sha256sum '+phone+'; fi')
            if value.split()[:1]==[expected]:
                sh('rm '+phone)
                scan(phone)
            else:note('Check '+source.name+' manually. It was moved, modified or unavailable.')
        except Exception:note('Could not confirm sample cleanup for '+phone)
def getgrid(comp):
    for k in range(4):
        if k==2:
            key('KEYCODE_HOME')
            launch(comp)
        hit=thumbnail(screenshot())
        if hit:return hit
        time.sleep(.32)
    return None
def open_card(comp,f):
    point=getgrid(comp)
    if point:tap(*point)
    else:
        note('WAITING for '+f.name+'. Open the four-color sample on the phone.')
        if ask('Return when full-screen / S skip / Q finish',['','S'])=='S':return False
    return True
def observe():
    found=[]
    start=time.monotonic()
    for wait in (0,.1,.43,.16,.32,.08,.54,.21,.39,.12,.26,.5):
        time.sleep(wait)
        order=detect(screenshot())
        if order in ('0123','1230','2301','3012'):found.append(order)
        if len(set(found))>=3:break
    note('Observed %d distinct frames in %d recognized views over %.1f s.'%(len(set(found)),len(found),time.monotonic()-start))
    if len(set(found))>=2:return 'moving'
    return 'static' if len(found)>=5 else 'unclear'
def motion(f,comp):
    name=f.name
    im=Image.open(f)
    if im.n_frames!=4:raise RuntimeError('Unexpected frame count in '+name)
    local=[]
    for k in range(4):
        im.seek(k)
        screen=Image.new('RGB',(720,1600))
        screen.paste(im.convert('RGB').resize((720,720)),(0,440))
        local.append(detect(screen))
    if local!=['0123','1230','2301','3012']:raise RuntimeError('Sample verification failed for '+name)
    note('Testing '+name+' — four verified source frames, each lasting 480 ms.')
    with place(f):
        observations=[]
        for trial in range(3):
            if not open_card(comp,f):
                result('SKIP',name+' not opened')
                return
            state=observe()
            verify_event(name)
            if state!='moving' and trial==0:
                note('WAITING — watch the four-color image for 10 seconds without tapping.')
                reply=ask('M colors change / N stays still / S unsure / Q finish',['M','N','S'])
                if reply=='M':state='manual motion'
                elif reply=='N' and state=='static':state='static'
                else:state='unclear'
            observations.append(state)
            key('KEYCODE_BACK')
            if state!='static':break
        note(name+' observations: '+', '.join(observations))
        if observations[0] in ('moving','manual motion'):
            result('PASS',name+' motion detected or confirmed by tester')
        elif all(v=='static' for v in observations):
            result('REVIEW',name+' stayed static during the observed attempts. Check expected format support.')
            form(name,'Gallery displays '+name+' as a still image. The source contains four looping frames.','If animated '+f.suffix[1:].upper()+' playback is supported, the four colored areas should change positions repeatedly.',
                 '1. Copy Samples/'+name+' into Pictures without converting it.\n2. Open the image from the Gallery photo grid.\n3. Watch the colored areas for 10 seconds without tapping.',
                 str(len(observations))+' of '+str(len(observations))+' observed opens showed one frame. The tester also reported no visible movement on the first open.',
                 'Pending recording. Show the file playing in another viewer, then open the same file in Gallery.')
        else:result('REVIEW',name+' — inconclusive or inconsistent observations')
    time.sleep(.6)
def navigation(comp):
    f=samples/'orientation-1.jpg'
    note('Testing repeated open and Back navigation on a single sample.')
    with place(f):
        count=0
        for i in range(5):
            point=getgrid(comp)
            if not point:break
            guard()
            sh('input tap %d %d'%point)
            time.sleep(.4)
            shown=detect(screenshot())
            if shown!='0123':break
            guard()
            sh('input keyevent KEYCODE_BACK')
            time.sleep(.36)
            if not thumbnail(screenshot()):break
            count+=1
        result('PASS' if count==5 else 'REVIEW','Verified %d of 5 planned open and Back cycles.'%count)
        verify_event('repeated open and Back navigation')
def manual(title,steps,expected):
    note('\n'+title+'\n'+steps+'\nExpected — '+expected)
    status=answer()
    if status=='F':
        detail=input('Briefly describe what happened: ').strip()
        while not detail:detail=input('What did you see? ').strip()
        occurrence=input('Failures / completed attempts, e.g. 1/2. Press Return if unknown: ').strip()
        match=re.fullmatch(r'(\d+)\s*/\s*(\d+)',occurrence)
        if not match or not 0<int(match[1])<=int(match[2]):occurrence='Manually observed. Exact frequency not recorded.'
        form(title,title+' — '+detail,expected,'1. Open the Gallery test album containing cards A, B and C.\n2. '+steps,occurrence,'Pending user recording. Include the action and its visible result.')
    result({'P':'PASS','F':'REVIEW','S':'SKIP'}[status],'Tester response — '+title)
    verify_event(title)
def guided():
    from contextlib import ExitStack
    with tempfile.TemporaryDirectory() as tmp,ExitStack() as stack:
        for letter,shade in zip('ABC',('#1355BC','#A93459','#14664D')):
            path=Path(tmp)/('QA_'+letter+'.jpg')
            im=Image.new('RGB',(1000,1000),shade)
            brush=ImageDraw.Draw(im)
            for y,size,label in [(420,430,letter),(770,80,'GALLERY TEST')]:
                brush.text((500,y),label,font=ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',size),anchor='mm',fill='white')
            im.save(path,quality=95)
            stack.enter_context(place(path))
        note('\nGUIDED TESTS — use only the blue A, pink B and green C cards in '+folder.split('/')[-1]+'.\nSkip features you cannot find. Never empty Trash or confirm permanent deletion. Return to the test album between checks.')
        manual('Multiple selection','Long-press A, select B and C, then deselect B. Check the count and exit selection.','Only A and C remain selected with a count of 2. Exiting clears selection.')
        manual('Favorites','Favorite A. Reopen Favorites, confirm A appears once, then remove A from Favorites.','A appears once, then leaves Favorites while staying in its original album.')
        manual('Cancel an edit','Open B, start a crop, then cancel and discard the edit. Reopen B.','The original B remains uncropped and no edited copy appears.')
        manual('Rotate the viewer','Open C, turn the device sideways and back with auto-rotate already enabled. Skip if rotation is locked.','The same photo remains visible, with no stretching or overlapping controls.')
        manual('Trash and restore','Select only C. Use Move to Trash only if reversible. Open Trash, restore C, and check its original album. Skip permanent deletion.','C leaves the grid and returns once to the original album after restore.')
        manual('Create and rename an album','If Gallery offers Copy, copy only A to a new album QA-temp-'+folder[-5:]+'. Rename that new album by adding -2. Reopen it. Skip if you can only move the original.','The new album shows its new name and contains one copy of A. The original remains in place.')
        note('Any extra copy or album you created is left for you to inspect. Cleanup checks only the three original test files.')
def main():
    global pkg,environment,folder,seen
    note('Gallery QA round 3 — '+datetime.datetime.now().isoformat(timespec='seconds'))
    if adb('get-state')!='device':raise RuntimeError('Unlock the phone and verify its USB connection.')
    pkg=foreground()
    if pkg!=TAG:raise RuntimeError('Open the Gallery photo grid, newest items first, and run again.')
    environment=' / '.join((sh('getprop ro.product.model'),'Android '+sh('getprop ro.build.version.release'),sh('getprop ro.build.display.id'),pkg,sh('dumpsys package '+pkg+' | grep -m1 versionName=')))
    note(environment)
    comp=sh('cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER '+pkg).splitlines()[-1]
    if not re.fullmatch(re.escape(pkg)+r'/[\w.]+',comp):raise RuntimeError('Gallery launcher unavailable.')
    base=screenshot()
    if base.width>=base.height or card(base):raise RuntimeError('Use the portrait photo grid with no earlier four-color test card visible.')
    seen=event_lines()
    folder='/sdcard/Pictures/GalleryQA_'+secrets.token_hex(6)
    if sh('mkdir '+folder+' && echo CREATED')!='CREATED':raise RuntimeError('Could not create an isolated test album.')
    note('Temporary album '+folder+'. Watch Terminal for prompts. Press Q at a prompt to finish.')
    try:
        for name in ('motion.gif','motion.webp'):
            motion(samples/name,comp)
            if thumbnail(screenshot()):
                time.sleep(1.5)
                if thumbnail(screenshot()):raise RuntimeError('A previous sample is still visible. Check the grid.')
        navigation(comp)
        note('WAITING — automated checks complete. Return to the Gallery grid. Six optional guided checks are ready.')
        if ask('Return for guided tests / Q finish',[''])=='':guided()
    finally:
        try:
            if sh('rmdir '+folder+' 2>/dev/null && echo REMOVED || true')=='REMOVED':note('Temporary album removed.')
            else:note('Please check for leftover test items in '+folder)
            verify_event('end of round')
        except Exception as e:note('Final check — '+str(e))
        note('Round 3 outcomes '+str(dict(totals)))
        if issues.exists():note('Review drafts in '+issues.name)
if __name__=='__main__':
    try:main()
    except (End,KeyboardInterrupt,EOFError):note('Finished at tester request or end of input.')
    except Exception as exc:note('STOP  '+str(exc))
    print('Report saved to',report)
