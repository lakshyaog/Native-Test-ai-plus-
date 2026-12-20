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
report=root/('Results '+datetime.datetime.now().strftime('%Y-%m-%d %H-%M-%S')+'.txt')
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
def manual_open(f):
    note('WAITING in Terminal — '+f.name+' was not recognized in the photo grid.')
    card(screenshot(),True)
    response=input('If you see the new four-color test image, open it full-screen and press Enter here. Type S to skip or Q to stop and clean up: ').strip().upper()
    if response=='Q':raise CancelTest()
    if response:return False
    if not detect(screenshot()):
        note('Full-screen sample could not be verified. Stopping safely.')
        raise CancelTest()
    return True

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
def summarize(f,attempts,route):
    name=f.name
    first=attempts[0]
    if first=='grid':result('REVIEW',name+' — grid still visible after thumbnail tap')
    elif first=='upright' and len(set(attempts))>1:
        result('REVIEW',name+' — inconsistent results: '+', '.join(attempts))
    elif first=='upright':
        result('PASS',name+' — visible, correct color order')
    elif first=='moving':result('PASS',name+' — multiple frames visible')
    elif first=='unavailable':result('SKIP',name+' — no verified Gallery viewer for this intent')
    elif first=='static':result('REVIEW',name+' — no motion observed. Check whether playback requires tapping Play.')
    elif first.isdigit():
        result('REVIEW',name+' — unexpected color order on attempts '+', '.join(attempts))
        valid=[s for s in attempts if s.isdigit() or s=='upright']
        if name.startswith('orientation-') and len(valid)>=2 and valid.count(first)>=2:
            layout=', '.join(['red','green','blue','yellow'][int(k)] for k in first)
            form(name,'Gallery displays '+name+' with the wrong orientation. The four corners read '+layout+' from left to right, top row first.','The arrow points up and the corners are red, green, blue and yellow in reading order.','1. Copy '+name+' from Samples into Pictures without re-encoding it.\n2. '+route+'\n3. Compare the arrow and the corners with orientation-1.jpg.',str(valid.count(first))+' of '+str(len(valid))+' verified opens in this run.','Record opening the original and showing the arrow and all four corners. No evidence attached yet.')
    else:result('REVIEW',name+' — viewer opened but the image pattern could not be verified')
def reports():
    for (name,kind),times in faults.items():
        desc='Android recorded a Gallery '+kind+' during '+name+'. The exact trigger needs manual verification.'
        step='Open '+name+' from Pictures using Gallery.'
        form(name,desc,'Gallery should remain responsive and display supported media or explain any unsupported format.','1. Copy the sample file(s) from Samples into Pictures.\n2. '+step+'\n3. Watch for an app exit or a system warning.',str(len(times))+' system event(s) observed. Repeatability unverified.','Capture the action immediately before the app exits or stops responding. No evidence attached yet.')
    note('Summary of media checks: '+str(dict(totals)))
    checked=sum(totals[k] for k in ('PASS','REVIEW','SKIP'))
    note('Recorded outcomes for %d of 25 samples. REVIEW and SKIP need follow-up.'%checked)
    if issues.exists():note('Drafts for reproduction: '+issues.name)
    else:note('No issue drafts generated. This does not exclude other defects.')
def remove_sample(path):
    sh('rm -f '+shlex.quote(path))
    scan(path)
def native_case(f,comp,orientations):
    for idx in range(3):
        if idx==1:time.sleep(.6)
        if idx==2:
            key('KEYCODE_HOME')
            launch(comp)
        point=thumbnail(screenshot(),True)
        if point:break
    if point:
        xy,order=point
        orientations.append(order)
        tap(*xy)
    elif not manual_open(f):return 'missing'
    motion=f.name.startswith('motion') or f.name=='clip.mp4'
    observed=[]
    for n in range(4 if motion else 2):
        if n:time.sleep(.19*n)
        screen=screenshot()
        match=card(screen)
        if match and match[1]=='grid':return 'grid'
        a=match[3] if match and match[1]=='viewer' else None
        if a:observed.append(a)
        if not motion and a=='0123':break
    key('KEYCODE_BACK')
    if not observed:return 'unrecognized'
    if motion:return 'moving' if len(set(observed))>1 else 'static'
    if observed[-1]=='0123':return 'upright'
    return observed[0] if len(observed)==2 and len(set(observed))==1 else 'uncertain'
def native_test(f,comp):
    states=[]
    orientations=[]
    exif=f.name.startswith('orientation-')
    for i in range(3):
        state=native_case(f,comp,orientations)
        states.append(state)
        if not state.isdigit() and i==0 and not(exif and orientations and orientations[0]!='0123'):break
        if state in ('missing','grid','unrecognized'):break
    if states[0]=='missing':return False
    note('Gallery grid  '+f.name+'  '+', '.join(states))
    if exif:
        note('Thumbnail corner order  '+(', '.join(orientations) or 'manually opened'))
        incorrect=[o for o in orientations if o!='0123']
        if incorrect and len(orientations)==len(states) and all(s=='upright' for s in states):
            result('REVIEW',f.name+' — thumbnail orientation differs from the full image on %d of %d opens'%(len(incorrect),len(states)))
            if incorrect.count(incorrect[0])>=2:
                layout=', '.join(['red','green','blue','yellow'][int(c)] for c in incorrect[0])
                form(f.name,'The thumbnail of '+f.name+' has the wrong orientation. Its corner colors in reading order are '+layout+'. The full-screen image is upright.',
                     'The thumbnail and full-screen photo should have matching orientation. The corners should be red, green, blue and yellow in reading order.',
                     '1. Copy Samples/'+f.name+' into Pictures without re-encoding it.\n2. Open the main Gallery photo grid and check the thumbnail.\n3. Open the photo, then go back and compare the corner positions.',
                     '%d of %d verified opens in the same session.'%(incorrect.count(incorrect[0]),len(states)),
                     'Capture the grid and full-screen views in one recording. Evidence pending.')
            return True
    summarize(f,states,'Open Gallery and tap the newly added thumbnail in the Photos grid.')
    return True
def run_formats(folder,comp,paths,extra):
    # Show only one color card at a time. Never tap a generic grid coordinate.
    for n,f in enumerate(extra,1):
        path=folder+'/'+f.name
        note('Testing %d/%d  %s'%(n,len(extra),f.name))
        if foreground()!=pkg:
            if foreground()!=homepkg:raise RuntimeError('Another window has focus. Return to Gallery before retrying.')
            launch(comp)
        paths.append(path)
        try:
            adb('push',str(f),path)
            sh('touch '+shlex.quote(path))
            scan(path)
            time.sleep(1.0)
            if not native_test(f,comp):
                result('SKIP',f.name+' — user skipped an unrecognized thumbnail')
        except (RuntimeError,subprocess.TimeoutExpired) as e:
            result('SKIP',f.name+' — '+(str(e) if isinstance(e,RuntimeError) else 'command timed out'))
            if n==1 or totals['SKIP']>=3:
                raise RuntimeError('Paused testing after setup errors. Check the latest SKIP line.')
        finally:
            try:events(f.name)
            except RuntimeError as e:note('Event check unavailable — '+str(e))
            try:
                remove_sample(path)
                paths.remove(path)
            except RuntimeError as e:
                if sh('if [ -e '+shlex.quote(path)+' ]; then echo EXISTS; fi'):
                    raise RuntimeError('Could not remove the last sample. Retrying during cleanup.')
                note('Cleanup scan warning — '+str(e))
        if faults:break
        if foreground()==pkg:
            for _ in range(3):
                if not thumbnail(screenshot()):break
                time.sleep(.65)
            else:
                key('KEYCODE_HOME')
                launch(comp)
                if thumbnail(screenshot()):
                    raise RuntimeError('Previous test thumbnail still present after cleanup. Stopped to prevent a false identification.')
    if foreground()==pkg and not faults:note('Finished media checks in Gallery.')

def run_suite(folder,comp,paths):
    global seen
    files=sorted(f for f in samples.iterdir() if f.name in allowed)
    if len(files)!=27:raise RuntimeError('The original Samples folder is required.')
    seen=event_lines()
    base=screenshot()
    if base.width>=base.height:raise RuntimeError('Keep the phone upright in portrait mode.')
    if thumbnail(base):raise RuntimeError('A similar test card is already visible. Open a clean newest-first photo grid.')
    note('25 samples. Each temporary file is removed after its test. No double-tap tests.')
    note('Corner order 0123 means red, green, blue, yellow in reading order.')
    extra=[f for f in files if f.name not in ('test.jpg','test.png')]
    def priority(f):
        if f.name.startswith('orientation-'):return 0
        if f.name in ('landscape.jpg','portrait.png','large.jpg','wide.jpg','tall.jpg','odd.png'):return 1
        if f.name.startswith('motion.') or f.name=='clip.mp4':return 3
        return 2
    run_formats(folder,comp,paths,sorted(extra,key=priority))
def main():
    global pkg,environment,homepkg
    note('Gallery QA — Media test 2, revision 3  '+datetime.datetime.now().isoformat(timespec='seconds'))
    print('Open Gallery on the unlocked Nova 2 Power and keep the latest photos visible.\nOnly sample files will be removed. Screen images stay in memory.')
    for attempt in range(12):
        try:
            state=adb('get-state')
            if state=='device':break
        except RuntimeError as e:
            if attempt==0:note('Waiting for USB connection — '+str(e))
            if attempt==11:raise
        time.sleep(1.5)
    if state!='device':raise RuntimeError('Nova 2 Power unavailable.')
    if not samples.is_dir():raise RuntimeError('Keep this command inside the Gallery QA folder beside Samples.')
    pkg=foreground()
    if pkg!='com.nxtquantum.gallery':raise RuntimeError('Open the Gallery photo grid on the unlocked phone and retry.')
    environment=' / '.join((sh('getprop ro.product.model'),'Android '+sh('getprop ro.build.version.release'),sh('getprop ro.build.display.id'),pkg,sh('dumpsys package '+pkg+' | grep -m1 versionName=')))
    note(environment)
    comp=sh('cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER '+pkg).splitlines()[-1]
    homepkg=sh('cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME').splitlines()[-1].split('/')[0]
    if not re.fullmatch(re.escape(pkg)+r'/[\w.]+',comp):raise RuntimeError('Cannot identify Gallery launcher.')
    guard()
    folder='/sdcard/Pictures/GalleryQA_'+secrets.token_hex(8)
    paths=[]
    if sh('mkdir '+folder+' && echo CREATED')!='CREATED':raise RuntimeError('Cannot create separate test folder.')
    try:run_suite(folder,comp,paths)
    finally:
        try:
            for p in paths:
                try:remove_sample(p)
                except Exception:note('Check cleanup of '+p)
            sh('rmdir '+folder)
            if sh('if [ -e '+folder+' ]; then echo EXISTS; fi'):raise RuntimeError()
            note('Confirmed removal of temporary sample folder.')
        except Exception:note('Check temporary folder on phone: '+folder)
        reports()
allowed=['alpha.png', 'clip.mp4', 'indexed.gif', 'landscape.jpg', 'large.jpg', 'motion.gif', 'motion.webp', 'odd.png', 'orientation-1.jpg', 'orientation-2.jpg', 'orientation-3.jpg', 'orientation-4.jpg', 'orientation-5.jpg', 'orientation-6.jpg', 'orientation-7.jpg', 'orientation-8.jpg', 'photo (copy).jpeg', 'photo.bmp', 'portrait.png', 'sample.webp', 'still.avif', 'tall.jpg', 'test.jpg', 'test.png', 'two.dots #1.png', 'wide.jpg', 'नमस्ते 01.JPG']

if __name__=='__main__':
    try:main()
    except RuntimeError as e:note('STOP  '+str(e))
    except (KeyboardInterrupt,CancelTest,EOFError):note('Stopped before completing the full run.')
    except Exception as e:
        import traceback
        note('STOP  '+type(e).__name__+' at line '+str(traceback.extract_tb(e.__traceback__)[-1].lineno))
    print('Report saved to',report)

