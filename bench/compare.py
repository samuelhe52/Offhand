"""macOS: compare isolated copies of the original and rewritten release apps.

python3 bench/compare.py /path/to/SayIt.app '/path/to/SayIt Local.app' /path/to/SenseVoiceSmall-Q8_0.gguf
Requires Swift and Accessibility permission. Quit existing instances first.
For a fully offline comparison disconnect networking, including WebKit, first.
Memory is native host footprint only; WebKit and shared services are excluded.
"""
import argparse
import ctypes as c
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import sqlite3
from statistics import median
import subprocess
import tempfile
import time
import wave

ROOT = Path(__file__).resolve().parents[1]
LIB = c.CDLL(None)


def uptime():
    # Python < 3.10 offsets time.monotonic() by the process start on macOS.
    return time.clock_gettime(time.CLOCK_UPTIME_RAW)


def footprint(pid):
    # rusage_info_v0: UUID followed by 10 uint64 counters (phys_footprint is #8).
    usage = (c.c_uint64 * 12)()
    if LIB.proc_pid_rusage(pid, 0, c.byref(usage)):
        raise OSError('proc_pid_rusage failed')
    return round(usage[9] / 2**20, 1)


def prepare(home, original, model, clips):
    identity = 'com.sayit.app' if original else 'io.github.samuelhe52.sayit'
    data = home / 'Library/Application Support' / identity
    weights = data / 'models'
    if original:
        weights /= 'sensevoice-small-gguf'
    weights.mkdir(parents=True)
    shutil.copyfile(model, weights / 'SenseVoiceSmall-Q8_0.gguf')
    settings = {'ui.language': 'en', 'workMode': 'local', 'aiEnabled': False,
                'localAsr.modelId': 'sensevoice-small-gguf', 'localAsr.accelerator': 'auto',
                'localAsr.language': 'auto', 'audioRetentionDays': -1}
    db = data / ('sayit.db' if original else 'profile.sqlite3')
    conn = sqlite3.connect(db)
    if original:
        settings.update(onboardingVersion='0.2.7', autoLaunchInitialized='true', autoLaunchArgsMigrated='true')
        conn.executescript('''
            CREATE TABLE app_settings(key TEXT PRIMARY KEY,value_json TEXT NOT NULL,updated_at INTEGER NOT NULL);
            CREATE TABLE history_records(id TEXT PRIMARY KEY,list_order INTEGER NOT NULL,timestamp INTEGER NOT NULL,
                favorite INTEGER DEFAULT 0,char_count INTEGER,duration_sec REAL,is_empty INTEGER DEFAULT 0,
                app_id TEXT,app_name TEXT,raw_json TEXT NOT NULL);
        ''')
        conn.executemany('INSERT INTO app_settings VALUES(?,?,0)', [(k,json.dumps(v)) for k,v in settings.items()])
        (data / 'audio').mkdir()
    else:
        settings['onboardingComplete'] = True
        conn.executescript('''
            PRAGMA auto_vacuum=INCREMENTAL;
            CREATE TABLE kv(name TEXT PRIMARY KEY,data TEXT NOT NULL);
            CREATE TABLE history(id TEXT PRIMARY KEY,timestamp INTEGER NOT NULL,data TEXT NOT NULL);
            CREATE TABLE audio(id TEXT PRIMARY KEY REFERENCES history(id) ON DELETE CASCADE,wav BLOB NOT NULL,saved_at INTEGER);
        ''')
        conn.execute("INSERT INTO kv VALUES('settings',?)", (json.dumps(settings),))
    now = int(time.time() * 1000)
    for i,lang in enumerate(clips):
        audio = ROOT / 'fixtures' / f'{lang}.wav'
        with wave.open(str(audio)) as sample:
            seconds = sample.getnframes() / sample.getframerate()
        key = f'replay{i}'
        row = dict(id=key, timestamp=now-i*1000, durationSec=seconds, audioDurationSec=seconds,
                   asrText='pending', llmText='pending', workMode='local', favorite=False, status='done',
                   asrMs=0, llmMs=0, charCount=7, isEmpty=False, hasAudio=True)
        if original:
            target = data / 'audio' / f'{key}.wav'
            shutil.copyfile(audio, target)
            row['audioFilePath'] = str(target)
            conn.execute('INSERT INTO history_records(id,list_order,timestamp,char_count,duration_sec,raw_json) VALUES(?,?,?,7,?,?)',
                         (key, i, row['timestamp'], seconds, json.dumps(row)))
        else:
            conn.execute('INSERT INTO history VALUES(?,?,?)', (key,row['timestamp'],json.dumps(row)))
            conn.execute('INSERT INTO audio VALUES(?,?,?)', (key,audio.read_bytes(),now))
    conn.commit()
    conn.close()
    return db


def verify(lang, text):
    tokens = re.findall(r'[^\W_]+', text.casefold())
    # SenseVoice Q8 sometimes spells the surname in the fixture as “Chn”.
    phrase = 'the quick brown fox jumps over the lazy dog please transcribe this sentence with punctuation numbers like 2026 and a name such as sarah'
    valid = (''.join(tokens) == '语音输入法测试成功' if lang == 'zh' else
             ' '.join(tokens) in {phrase+' chn', phrase+' chen'})
    if not valid:
        raise RuntimeError(f'Wrong transcript for {lang}: {text!r}')


def one(driver, binary, home, db, original, clips):
    # Keep the Metal cache across launches, but never reuse a completed result.
    with sqlite3.connect(db) as reset:
        table, column = ('history_records', 'raw_json') if original else ('history', 'data')
        reset.execute(f"UPDATE {table} SET {column}=json_set({column},'$.asrText','pending','$.llmText','pending')")
    reset.close()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    for var in ('HTTP_PROXY','HTTPS_PROXY','http_proxy','https_proxy'):
        env[var] = 'http://127.0.0.1:1'
    start = uptime()
    proc = subprocess.Popen([binary], env=env, cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        with subprocess.Popen([driver,str(proc.pid)], stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as ax:
            def send(value):
                print(value, file=ax.stdin, flush=True)

            def ready():
                if ax.stdout.readline().strip() != 'ready':
                    raise RuntimeError(f'Check the Accessibility driver for {binary.name}')

            try:
                ready()
                result = {'app':binary.name, 'ready_ms':round((uptime()-start)*1000)}
                # Request the first replay as soon as History is usable. It may
                # wait for model warmup; only subsequent requests are warm.
                runs = []
                conn = sqlite3.connect(f'{db.as_uri()}?mode=ro',uri=True)
                query = ('SELECT raw_json FROM history_records WHERE id=?' if original else 'SELECT data FROM history WHERE id=?')
                for i,lang in enumerate(clips):
                    send(i)
                    ready()
                    send('go')
                    before = int(ax.stdout.readline()) / 1e9
                    while True:
                        payload = conn.execute(query, (f'replay{i}',)).fetchone()
                        row = json.loads(payload[0]) if payload else {}
                        elapsed = uptime()-before
                        if row.get('asrText') not in (None,'pending'):
                            break
                        if elapsed > 45:
                            raise RuntimeError(f'{binary.name} did not commit {lang} row {i}: {row}')
                        time.sleep(.002)
                    text = row['asrText'].strip()
                    if i == 0:
                        result['launch_to_text_ms'] = round((before+elapsed-start)*1000)
                    verify(lang, text)
                    verify(lang, row.get('llmText') or text)
                    runs.append(dict(lang=lang, ms=round(elapsed*1000), text=text))
                    send('done')
                conn.close()
                time.sleep(1)
                result.update(native_host_idle_mib=footprint(proc.pid), first_ms=runs[0]['ms'], runs=runs)
                return result
            finally:
                if ax.poll() is None:
                    ax.stdin.close()
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('original','rewrite','model'):
        parser.add_argument(arg,type=Path)
    parser.add_argument('--pairs',type=int,default=4)
    args = parser.parse_args()
    binaries = [(app / 'Contents/MacOS' / name).resolve(strict=True)
                for app,name in ((args.original,'sayit'),(args.rewrite,'sayit-desktop'))]
    with tempfile.TemporaryDirectory() as tmp:
        driver = Path(tmp) / 'history'
        subprocess.run(['swiftc','-O',ROOT/'bench/history.swift','-o',driver],check=True)
        for binary in binaries:
            info = plistlib.loads((binary.parents[1] / 'Info.plist').read_bytes())
            subprocess.run([driver,'guard',info['CFBundleIdentifier']],check=True)
        results = [[],[]]
        clips = ['zh','en','zh','en','zh']
        profiles = []
        for idx, binary in enumerate(binaries):
            home = Path(tmp).resolve() / binary.name
            db = prepare(home,idx==0,args.model,clips)
            profiles.append((home,db))
            first = one(driver,binary,home,db,idx==0,clips[:2])
            print('Fresh home (excluded from medians):', json.dumps(first,ensure_ascii=False),flush=True)
        for pair in range(args.pairs):
            for idx in (pair%2,1-pair%2):
                sample = one(driver,binaries[idx],*profiles[idx],idx==0,clips)
                print(json.dumps(sample,ensure_ascii=False),flush=True)
                results[idx].append(sample)
        for binary,items in zip(binaries,results):
            metrics = {k: median(x[k] for x in items) for k in ('ready_ms','launch_to_text_ms','first_ms','native_host_idle_mib')}
            for lang in ('en','zh'):
                metrics[f'warm_{lang}_ms'] = median(run['ms'] for x in items for run in x['runs'][1:] if run['lang']==lang)
            print(binary.name,metrics)


if __name__=='__main__':
    main()
