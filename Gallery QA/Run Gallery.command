#!/Library/Frameworks/Python.framework/Versions/3.14/bin/python3
"""Local Gallery test for one USB-connected Nova 2 Power."""
from pathlib import Path
from PIL import Image, ImageDraw
import datetime, io, re, secrets, subprocess, tempfile, time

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
def tap(x,y,double=False):
    guard()
    cmd='input tap %d %d'%(x,y)
    if double:
        both='cmd input tap %d %d'%(x,y)
        sh(both+' && sleep 0.065 && '+both+' || ( '+cmd+'; '+cmd+' )')
    else:sh(cmd)
    time.sleep(.85)
def launch(comp):
    t=sh('am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n '+comp)
    time.sleep(1)
    guard()
    if 'Error:' in t: raise RuntimeError('Launcher activity returned an error.')
    ms=re.search(r'TotalTime:\s*(\d+)',t)
    note('PASS  Launcher returned to Gallery'+(' in '+ms[1]+' ms' if ms else '')+' (warm launch).')

# The middle row is distinctive in both formats. Detect all three adjacent stripes.
colors=[[(234,36,110),(22,216,197),(110,42,229)],[(52,87,232),(239,182,17),(27,183,78)]]
def fixture(i):
    im=Image.new('RGB',(1200,1200))
    pen=ImageDraw.Draw(im)
    for j,c in enumerate(colors[i]):
        pen.rectangle((400*j,0,400*j+399,1199),fill=c)
        pen.rectangle((400*j,0,400*j+399,165),fill=colors[i][(j+1)%3])
        pen.rectangle((400*j,1034,400*j+399,1199),fill=colors[i][(j+2)%3])
    return im
def near(a,b):
    return all(abs(i-j)<35 for i,j in zip(a,b))
def find(im,i):
    w,h=im.size
    small=im.resize((320,round(h*320/w)))
    pix=small.load()
    a,b,c=colors[i]
    hits=[]
    for y in range(10,small.height-10,4):
        x=0
        while x<320:
            if not near(pix[x,y],b):
                x+=3
                continue
            l=x
            while l>0 and near(pix[l-1,y],b):l-=1
            while x<320 and near(pix[x,y],b):x+=1
            width=x-l
            if width>=9 and l>width//2 and x+width//2<320 and near(pix[l-width//2,y],a) and near(pix[x+width//2,y],c):
                hits.append(((l+x)//2,y,width))
    if len(hits)<3:return None
    x,y,size=hits[len(hits)//2]
    return round(x*w/320),round(y*w/320),size/320
def validate_view(im,i):
    m=find(im,i)
    if not m or not .25<m[2]<.39:return False
    return True
def scan(p):
    sh('am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file://'+p)
def test_media(paths,comp):
    with tempfile.TemporaryDirectory() as tmp:
        for i,p in enumerate(paths):
            f=Path(tmp)/Path(p).name
            fixture(i).save(f)
            adb('push',str(f),p)
            scan(p)
            time.sleep(1.1)
    key('KEYCODE_HOME')
    launch(comp)
    for tries in range(4):
        im=screenshot()
        marks=[find(im,i) for i in range(2)]
        if all(marks):break
        time.sleep(1)
    if im.width>=im.height:
        raise RuntimeError('Use portrait orientation for this test.')
    if not any(marks):
        note('BLOCKED  No test thumbnails visible. Open the main Photos grid sorted newest first.')
        return
    note(('PASS' if all(marks) else 'PARTIAL')+'  Test thumbnails visible in grid: '+', '.join(fmt for fmt,m in zip(['PNG','JPEG'],marks) if m))
    i=1 if marks[1] else 0
    x,y,size=marks[i]
    if size>=.22 or not .08<y/im.height<.90:
        note('BLOCKED  Test thumbnail position could not be verified safely.')
        return
    tap(x,y)
    im=screenshot()
    if not validate_view(im,i):
        note('CHECK  Tapping the test thumbnail did not produce a recognized full-screen image.')
        return
    note('PASS  Opened and rendered the '+['PNG','JPEG'][i]+' test image.')
    x,y,width=find(im,i)
    measurements=[]
    for trial in range(3):
        tap(x,y,True)
        zoom=screenshot()
        sample=zoom.resize((100,100))
        center=sum(near(sample.getpixel((j,50)),colors[i][1]) for j in range(100))
        measurements.append(center)
        if center>width*125:
            note('PASS  Double-tap enlarged the central stripe from %.0f%% to %d%% of screen width.'%(100*width,center))
            tap(x,y,True)
            im=screenshot()
            if not validate_view(im,i):
                note('CHECK  Could not confirm zoom reset.')
                return
            note('PASS  Double-tap restored the fitted image.')
            break
        if not validate_view(zoom,i):
            note('CHECK  Double-tap result unrecognized.')
            return
    else:note('REVIEW  Double-tap zoom not detected in 3 attempts. Center stripe widths in percent: '+str(measurements)+'. Confirm manually.')
    key('KEYCODE_HOME')
    launch(comp)
    im=screenshot()
    if not validate_view(im,i):
        note('CHECK  Returning through the launcher did not restore the same image.')
        return
    note('PASS  Returned from Home to the same image.')
    if all(marks):
        w,h=im.size
        earlier=(marks[0][1]//max(1,int(size*w*3)), marks[0][0])<(marks[1][1]//max(1,int(size*w*3)),marks[1][0])
        for a,b in ([(20,80)] if earlier else [(80,20)]):
            guard()
            sh('input swipe %d %d %d %d 340'%(w*a//100,h//2,w*b//100,h//2))
            time.sleep(.85)
            im=screenshot()
            if validate_view(im,1-i):
                note('PASS  Horizontal swipe rendered the other test image ('+['PNG','JPEG'][1-i]+').')
                break
            if not validate_view(im,i):
                note('CHECK  Swipe result could not be identified.')
                break
        else:note('CHECK  Swipe did not show the other test image.')
    key('KEYCODE_BACK')
    im=screenshot()
    note('PASS  Back returned to the thumbnail grid.' if any((m:=find(im,j)) and m[2]<.2 for j in (0,1)) else 'CHECK  Grid return could not be verified.')
import mimetypes,shlex,urllib.parse,collections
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
def detect(im):
    # Locate the four solid areas in a fitted picture. Identify orientation by color order.
    im=ImageOps.contain(im,(270,540))
    w,h=im.size
    points=[[],[],[],[]]
    p=im.load()
    for y in range(2,h,3):
        for x in range(2,w,3):
            c=p[x,y]
            for j,rgb in enumerate(colors4):
                if max(abs(c[k]-rgb[k]) for k in (0,1,2))<32:
                    points[j].append((x,y))
                    break
    n=[len(ps) for ps in points]
    if min(n)<32 or min(n)<max(n)*.28 or sum(n)<w*h*.008:return None
    cen=[tuple(sum(ax)/len(ax) for ax in zip(*ps)) for ps in points]
    order=sorted(range(4),key=lambda i:cen[i][1])
    top,bot=sorted(order[:2],key=lambda i:cen[i][0]),sorted(order[2:],key=lambda i:cen[i][0])
    if cen[order[2]][1]-cen[order[1]][1]<6 or min(cen[b][0]-cen[a][0] for a,b in [top,bot])<9:return None
    if abs(sum(a for a,b in cen)/4-w/2)>w*.09:return None
    return ''.join(str(i) for i in top+bot)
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
def lookup(folder,f):
    kind='video' if f.suffix=='.mp4' else 'images'
    uri='content://media/external/'+kind+'/media'
    where="relative_path='Pictures/"+folder.split('/')[-1]+"/' AND _display_name='"+f.name.replace("'","''")+"'"
    s=sh('content query --uri '+uri+' --projection _id --where '+shlex.quote(where))
    ids=re.findall(r'_id=(\d+)',s)
    return uri+'/'+ids[0] if len(ids)==1 else None
def open_file(f,uri):
    mime=mimetypes.guess_type(str(f))[0] or {'webp':'image/webp','avif':'image/avif'}.get(f.suffix[1:])
    if not mime:return False
    cmd='am start -W -a android.intent.action.VIEW -d '+uri+' -t '+mime+' -p '+pkg
    r=sh(cmd)
    if 'Error:' in r or 'Exception' in r or 'Status: ok' not in r:return False
    time.sleep(.7)
    return foreground()==pkg
def one(f,uri):
    motion=f.name.startswith('motion') or f.name=='clip.mp4'
    if not open_file(f,uri):return 'unavailable'
    observed=[]
    for j in range(4 if motion else 2):
        if j:time.sleep(.31)
        a=detect(screenshot())
        if a:observed.append(a)
        if not motion and a=='0123':break
    if not observed:return 'unrecognized'
    if motion:return 'moving' if len(set(observed))>=2 else 'static'
    if observed[-1]=='0123':return 'upright'
    return observed[0] if len(observed)==2 and len(set(observed))==1 else 'uncertain'
def examine(f,uri):
    name=f.name
    attempts=[]
    for idx in range(3):
        if idx:
            if foreground()!=pkg:break
            key('KEYCODE_HOME')
        state=one(f,uri)
        attempts.append(state)
        events(name)
        if not state.isdigit() and idx==0:break
        if (name,'crash') in faults or (name,'ANR') in faults:break
    summarize(f,attempts,'In a file manager, open the original using Gallery.')
def summarize(f,attempts,route):
    name=f.name
    first=attempts[0]
    if first=='upright':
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
        step=('Open the Gallery photo grid with test.jpg and test.png, then open, zoom, resume and swipe between them.' if name=='grid checks' else 'Open '+name+' from Pictures using Gallery.')
        form(name,desc,'Gallery should remain responsive and display supported media or explain any unsupported format.','1. Copy the sample file(s) from Samples into Pictures.\n2. '+step+'\n3. Watch for an app exit or a system warning.',str(len(times))+' system event(s) observed. Repeatability unverified.','Capture the action immediately before the app exits or stops responding. No evidence attached yet.')
    note('Summary of media checks: '+str(dict(totals)))
    note('Separate grid checks are listed above. REVIEW and SKIP are not confirmed bugs.')
    if issues.exists():note('Drafts for reproduction: '+issues.name)
    else:note('No issue drafts generated. This does not exclude other defects.')
def thumbnail(frame):
    # Exactly one test card must be present. Ignore icons and controls.
    w,h=frame.size
    small=frame.resize((300,round(300*h/w)))
    p=small.load()
    pts=[[],[],[],[]]
    for y in range(int(.09*small.height),int(.90*small.height),3):
        for x in range(1,299,3):
            c=p[x,y]
            for k,ref in enumerate(colors4):
                if abs(c[0]-ref[0])<21 and abs(c[1]-ref[1])<21 and abs(c[2]-ref[2])<21:
                    pts[k].append((x,y))
                    break
    if min(map(len,pts))<12:return None
    def med(a):return sorted(a)[len(a)//2]
    centers=[tuple(med(r) for r in zip(*v)) for v in pts]
    x=sum(a for a,b in centers)/4
    y=sum(b for a,b in centers)/4
    dx=med([abs(a-x) for a,b in centers])
    dy=med([abs(b-y) for a,b in centers])
    if not (7<=dx<=42 and 7<=dy<=42 and .49<dx/dy<2.05):return None
    if len({(a>x,b>y) for a,b in centers})!=4:return None
    for k,(a,b) in enumerate(centers):
        if abs(abs(a-x)-dx)>.38*dx or abs(abs(b-y)-dy)>.38*dy:return None
        if sum(abs(u-a)<dx*.75 and abs(v-b)<dy*.75 for u,v in pts[k])<max(9,len(pts[k])*.4):return None
    if not (.09<y/small.height<.87):return None
    return round(x*w/300),round(y*w/300)
def remove_sample(path):
    sh('rm -f '+shlex.quote(path))
    scan(path)
def native_case(f,comp):
    for idx in range(3):
        if idx==1:time.sleep(.6)
        if idx==2:
            key('KEYCODE_HOME')
            launch(comp)
        point=thumbnail(screenshot())
        if point:break
    if not point:return 'missing'
    tap(*point)
    motion=f.name.startswith('motion') or f.name=='clip.mp4'
    observed=[]
    for n in range(4 if motion else 2):
        if n:time.sleep(.19*n)
        screen=screenshot()
        if thumbnail(screen):return 'grid'
        a=detect(screen)
        if a:observed.append(a)
        if not motion and a=='0123':break
    key('KEYCODE_BACK')
    if not observed:return 'unrecognized'
    if motion:return 'moving' if len(set(observed))>1 else 'static'
    if observed[-1]=='0123':return 'upright'
    return observed[0] if len(observed)==2 and len(set(observed))==1 else 'uncertain'
def native_test(f,comp):
    states=[]
    for i in range(3):
        state=native_case(f,comp)
        states.append(state)
        if not state.isdigit() and i==0:break
        if state in ('missing','grid','unrecognized'):break
    if states[0]=='missing':return False
    note('Gallery grid  '+f.name+'  '+', '.join(states))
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
            scan(path)
            time.sleep(.65)
            if not native_test(f,comp):
                uri=lookup(folder,f)
                if uri:examine(f,uri)
                else:result('SKIP',f.name+' — thumbnail and media entry unavailable')
                if foreground()==pkg and uri:
                    key('KEYCODE_BACK')
        except (RuntimeError,subprocess.TimeoutExpired) as e:
            result('SKIP',f.name+' — '+(str(e) if isinstance(e,RuntimeError) else 'command timed out'))
        finally:
            try:events(f.name)
            except RuntimeError as e:note('Event check unavailable — '+str(e))
            remove_sample(path)
            paths.remove(path)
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
    if foreground()==pkg and not faults:key('KEYCODE_HOME')

def run_suite(folder,comp,paths):
    global seen
    files=sorted(f for f in samples.iterdir() if f.name in allowed)
    if len(files)!=27:raise RuntimeError('The original Samples folder is required.')
    seen=event_lines()
    note('Part 1 — grid, zoom, resume, swipe and Back')
    grid=[folder+'/test.png',folder+'/test.jpg']
    paths.extend(grid)
    try:
        test_media(grid,comp)
    except RuntimeError as e:
        note('Grid check interrupted — '+str(e))
    finally:events('grid checks')
    if foreground()!=pkg:raise RuntimeError('Return to the Gallery grid before retrying.')
    if faults:return
    note('Part 2 — checking 25 samples individually')
    extra=[f for f in files if f.name not in ('test.jpg','test.png')]
    run_formats(folder,comp,paths,extra)
def main():
    global pkg,environment,homepkg
    note('Gallery QA v2  '+datetime.datetime.now().isoformat(timespec='seconds'))
    print('Open Gallery on the unlocked Nova 2 Power and keep the latest photos visible.\nOnly sample files will be removed. Screen images stay in memory.')
    try:state=adb('get-state')
    except RuntimeError as e:
        note('Connection pending — '+str(e))
        input('Check the cable. If prompted on the phone, authorize this Mac only if trusted. Then press Return here. ')
        state=adb('get-state')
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
    except KeyboardInterrupt:note('Interrupted.')
    except Exception as e:
        import traceback
        note('STOP  '+type(e).__name__+' at line '+str(traceback.extract_tb(e.__traceback__)[-1].lineno))
    print('Report saved to',report)

