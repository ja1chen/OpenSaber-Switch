#!/usr/bin/env python3
"""Convert a supplied clip to bounded JPEG frames + PCM for the pinned NX runtime."""
from pathlib import Path
import argparse, hashlib, json, struct, subprocess, tempfile

p = argparse.ArgumentParser()
p.add_argument('source', type=Path)
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
assert not a.output.exists(), 'Choose a new asset directory'
probe = json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-show_format','-of','json',str(a.source)]))
v = next(s for s in probe['streams'] if s['codec_type']=='video')
duration = float(probe['format']['duration'])
assert 0 < duration <= 30 and int(v['width']) <= 1920 and int(v['height']) <= 1920
fps = 24
with tempfile.TemporaryDirectory(prefix='saber-intro-') as t:
    frames = Path(t)
    subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-i',str(a.source),'-an','-vf',f'fps={fps},setsar=1','-q:v','2',str(frames/'%05d.jpg')],check=True)
    images = [f.read_bytes() for f in sorted(frames.glob('*.jpg'))]
    assert 0 < len(images) <= 720
    offsets = [0]
    for data in images: offsets.append(offsets[-1]+len(data))
    header = {'width':int(v['width']),'height':int(v['height']),'fps':fps,'duration':duration,'offsets':offsets}
    h = json.dumps(header,separators=(',',':')).encode()
    body = b'OSINTRO1'+struct.pack('<I',len(h))+h+b''.join(images)
    a.output.mkdir(parents=True)
    (a.output/'clip.frames').write_bytes(body)
    subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-i',str(a.source),'-vn','-c:a','pcm_s16le',str(a.output/'clip.wav')],check=True)
    metadata = {'source':'User-supplied startup clip','source_sha256':hashlib.sha256(a.source.read_bytes()).hexdigest(),'duration':duration,'fps':fps,'frames':len(images),'width':header['width'],'height':header['height'],'frames_sha256':hashlib.sha256(body).hexdigest(),'audio_sha256':hashlib.sha256((a.output/'clip.wav').read_bytes()).hexdigest(),'conversion':'ffmpeg JPEG quality 2, original dimensions, 24 fps; PCM s16le at original sample rate; audio preserved','runtime':'Existing NX JPG/WAV modules; one decoded frame pending and one texture, worker JPEG decode; no native rebuild'}
    (a.output/'SOURCE.json').write_text(json.dumps(metadata,indent=2)+'\n')
    print(json.dumps(metadata,indent=2))
