"""Paired Monte Carlo on actual world A exports. Python 3.10+, standard library."""
import argparse
import collections
import csv
import json
import math
import random
from statistics import mean

BASIC = {'mat_wood', 'mat_resin', 'mat_moss', 'mat_gel', 'mat_fiber'}
PREMIUM = {'mat_parts', 'mat_flame_petal', 'mat_night_frost_fruit'}
STEP = 0.5
SECONDS = 75
DOOR = complex(0, 4.15)


def unit(angle):
    return complex(math.cos(angle), math.sin(angle))


def cell(p):
    return (math.floor(p.real / 24), math.floor(p.imag / 24))


def nearby(index, p):
    x, z = cell(p)
    for cx in range(x-1, x+2):
        for cz in range(z-1, z+2):
            yield from index.get((cx, cz), ())


def load_map(data):
    children = collections.defaultdict(list)
    lamps = []
    for i, (x, z, parent) in enumerate(data['nodes']):
        children[parent].append(i)
        lamps.append(complex(x, z))
    index = collections.defaultdict(list)
    for x, z, kind, name in data['points']:
        # Ignore common supplies, starter reward and resources unavailable in daylight.
        if kind in BASIC or name == 'DoorwayStarterChest' or kind == 'mat_night_frost_fruit':
            continue
        p = complex(x, z)
        if any(k == kind and abs(p-q) < 7 for q, k in nearby(index, p)):
            continue
        index[cell(p)].append((p, kind))
    wet = set(map(tuple, data['water']))
    return lamps, children, index, wet


def walk(layout, seed, road, veteran, view, straight, front):
    lamps, children, index, wet = layout
    route = random.Random(seed)
    choices = random.Random(seed ^ 0xCF55)
    p = DOOR
    yaw = unit(route.uniform(0, math.tau))
    speed = route.uniform(3.1, 4.0)
    node = min(children[-1], key=lambda j: abs(lamps[j]-p)) if road else None
    if road and front:
        node = max(children[-1], key=lambda j: lamps[j].imag / abs(lamps[j]))
    goal = lamps[node] if road else p + 310*unit(route.uniform(-.7, math.pi+.7))
    departure = None
    seen, recent, hits, signs = set(), [], [], []
    first_view = SECONDS
    detour = None
    reached, chained = [], []
    for tick in range(2*SECONDS):
        t = tick * STEP
        if departure is None and (abs(goal-p) < 2 if road else abs(p) >= 20):
            departure = t
        if detour is None and abs(goal-p) < 2:
            if children[node]:
                node = route.choice(children[node])
                goal = lamps[node]
            else:
                node = None
                goal = p + 320 * p / max(abs(p), .01)
        best = None
        for q, kind in nearby(index, p):
            if q in seen:
                continue
            local = (q-p) * yaw
            # 16:9 orthographic, height 16.5, pitch 38 degrees. Smaller items
            # are harder to identify. One attention draw per site per outing.
            small = kind.startswith('mat_')
            extent = view * (.81 if small else 1.)
            if abs(local.real) > 14.67*extent or abs(local.imag) > 13.40*extent:
                continue
            first_view = min(first_view, t)
            seen.add(q)
            prob = .86 if not small else (.68 if kind in PREMIUM else .47)
            if kind in recent[-2:]:
                prob *= .45
            if veteran and kind != 'chest':
                prob *= .55 if small else .78
            draw = choices.random()
            if draw < prob and (best is None or draw/prob < best[0]):
                best = (draw/prob, q, kind)
        if best is not None:
            _, q, kind = best
            recent.append(kind)
            if not hits or t-hits[-1] >= 2:
                hits.append(t)
                signs.append(int(((goal-p).conjugate() * (q-p)).imag > 0))
                if reached and t-reached[-1] <= 12:
                    chained.append(reached[-1])
            if not straight and detour is None and choices.random() < (.40 if veteran else .70):
                detour = q
        target = goal if detour is None else detour
        if detour is not None and abs(detour-p) < 2.5:
            reached.append(t)
            detour = None
            target = goal
        # Water is traversable. Approximate reduced movement at sampled cells.
        step = speed * STEP
        if (round(p.real/3), round(p.imag/3)) in wet:
            step *= .65
        if abs(target-p) > .01:
            p += (target-p) / abs(target-p) * min(step, abs(target-p)) * unit(route.gauss(0, .16))
    gaps = [b-a for a, b in zip([0]+hits, hits+[SECONDS])]
    complete = [v for v in reached if v < SECONDS-12]
    departure = departure if departure is not None else SECONDS
    after = next((v-departure for v in hits if v >= departure), SECONDS)
    return dict(post15=after <= 15, post90=after, first=hits[0] if hits else SECONDS, visible=first_view,
                longest=max(gaps), count=len(hits), tail=max(gaps) >= 20,
                chain=sum(v in chained for v in complete), visits=len(complete),
                gaps=gaps[1:-1], signs=signs, hits=hits)


def quantile(xs, p):
    return sorted(xs)[math.ceil(len(xs)*p)-1]


def summarize(rows):
    gaps = [g for r in rows for g in r['gaps']]
    same = [a == b for r in rows for a, b in zip(r['signs'], r['signs'][1:])]
    return dict(post15=mean(r['post15'] for r in rows),
                post90=quantile([r['post90'] for r in rows], .9),
                view90=quantile([r['visible'] for r in rows], .9),
                first90=quantile([r['first'] for r in rows], .9),
                first15=mean(r['first'] <= 15 for r in rows),
                hits=mean(r['count'] for r in rows),
                gap90=quantile([r['longest'] for r in rows], .9),
                tail=mean(r['tail'] for r in rows),
                chain=sum(r['chain'] for r in rows)/(sum(r['visits'] for r in rows) or math.nan),
                side_same=mean(same) if same else 0,
                gap_cv=math.sqrt(mean(x*x for x in gaps)/mean(gaps)**2 - 1) if gaps else 0)


def run(path, start, count, n, view, straight=False, front=False):
    results = {}
    with open(path) as f:
        for line in f:
            data = json.loads(line)
            idx = (data['seed']-905217)//7919
            if not start <= idx < start+count:
                continue
            layout = load_map(data)
            for road in (True, False):
                for veteran in (False, True):
                    group = ('road' if road else 'free') + ('-experienced' if veteran else '-new')
                    results[group, data['seed']] = [
                        walk(layout, data['seed']*100000 + i, road, veteran, view, straight, front) for i in range(n)]
    if len(results) != 4*count:
        raise ValueError(f'Expected {count} unique maps, got {len(results)//4}')
    return results


def show(results):
    for group in sorted(set(k[0] for k in results)) + ['all']:
        rows = [r for (g, s), batch in results.items() if g == group or group == 'all' for r in batch]
        print(group, len(rows), ' '.join('%s=%.3f' % pair for pair in summarize(rows).items()))



def paired_interval(control, trial):
    # Resample whole maps. Trajectories from the same map are correlated.
    if control.keys() != trial.keys():
        raise ValueError('Expected same seeds and player groups')
    rng = random.Random(1622)
    seeds = sorted(set(s for g, s in control))
    for metric in ('post15', 'hits', 'longest', 'tail', 'chain'):
        if metric == 'chain' and not any(r['visits'] for rows in trial.values() for r in rows):
            continue

        def value(batches, s):
            rows = [r for (g, k), batch in batches.items() if k == s for r in batch]
            if metric == 'chain':
                return sum(r['chain'] for r in rows)/max(1, sum(r['visits'] for r in rows))
            return mean(r['count' if metric == 'hits' else metric] for r in rows)
        delta = [value(trial, s)-value(control, s) for s in seeds]
        estimates = sorted(sum(rng.choices(delta, k=len(delta)))/len(delta) for _ in range(4000))
        print('delta %-8s %+.4f [%.4f, %.4f]' % (metric, mean(delta), estimates[100], estimates[3899]))


def predict(results, path):
    """Learn on alternating maps, evaluate on the other half, then reverse.
    Can time since last hit or previous side improve held-out predictions?
    Brier skill >0 measures relative reduction in mean squared probability error.
    """
    training = [collections.Counter(), collections.Counter()]
    totals = [collections.Counter(), collections.Counter()]
    for (g, seed), rows in results.items():
        fold = (seed-905217)//7919 % 2
        def add(key, y):
            totals[fold][key] += 1
            training[fold][key] += int(y)
        for row in rows:
            for prev, side in zip(row['signs'], row['signs'][1:]):
                add(('side', g, prev), side)
            hits = row['hits']
            i = 0
            for t in range(5, SECONDS-3, 2):
                while i < len(hits) and hits[i] <= t:
                    i += 1
                if not i or t-hits[i-1] < 2:
                    continue  # Exclude the artificial two-second merge window.
                age = min(6, int((t-hits[i-1])//3))
                add(('time', g, t//15, age), i < len(hits) and hits[i] <= t+3)
    # Count lamps without attention noise. Check a 12 m corridor, counting
    # objects on their nearest projection along each edge, excluding endpoints.
    with open(path) as f:
        for line in f:
            data = json.loads(line)
            if ('road-new', data['seed']) not in results:
                continue
            fold = (data['seed']-905217)//7919 % 2
            lamps, _, index, _ = load_map(data)
            depths = {}
            for j, (_, _, parent) in enumerate(data['nodes']):
                if parent < 0:
                    depths[j] = 0
                    continue
                depths[j] = depths[parent]+1
                a, b = lamps[parent], lamps[j]
                z = b-a
                mid = (a+b)/2
                visible = False
                for loc in (a, mid, b):
                    for q, _ in nearby(index, loc):
                        rel = (q-a)/z
                        if 0 < rel.real < 1 and abs(rel.imag)*abs(z) <= 12:
                            visible = True
                            break
                    if visible:
                        break
                for period in (2,3,4):
                    add(('lamp%d' % period, int(abs(mid)//100), depths[j] % period), visible)
    for task in ('time', 'side', 'lamp2', 'lamp3', 'lamp4'):
        base_loss = full_loss = 0
        for fold in (0, 1):
            other = 1-fold
            for key, n in totals[fold].items():
                if key[0] != task:
                    continue
                y = training[fold][key]
                group = [k for k in totals[other] if k[:-1] == key[:-1]]
                p = (sum(training[other][k] for k in group)+1)/(sum(totals[other][k] for k in group)+2)
                q = (training[other][key]+30*p)/(totals[other][key]+30)
                base_loss += y*(1-p)**2 + (n-y)*p*p
                full_loss += y*(1-q)**2 + (n-y)*q*q
        if base_loss:
            print('%s Brier skill %.3f%%' % (task, 100*(1-full_loss/base_loss)))


def spatial(path, start, count):
    # Per map, per axis, so randomizing the phase of a grid cannot hide it.
    from cmath import exp
    waves = collections.defaultdict(list)
    counts = collections.defaultdict(list)
    with open(path) as f:
        for line in f:
            data = json.loads(line)
            if not start <= (data['seed']-905217)//7919 < start+count:
                continue
            pts = data['points']
            for axis in (0, 1):
                coords = [q[axis] for q in pts]
                for m in range(6, 49):
                    w = 1j * math.tau / m
                    waves[m].append(abs(sum(exp(x*w) for x in coords))/len(coords))
            counts['resources'].append(sum(q[2].startswith('mat_') for q in pts))
            counts['chests'].append(sum(q[2]=='chest' for q in pts))
            counts['beetles'].append(sum(q[2]=='GiantBeetle' for q in pts))
            counts['detour'].append(sum(q[3].startswith('lantern_detour_') for q in pts))
            counts['populate_ms'].append(data['ms'])
            for ring, lo, hi in [('near', 0, 100), ('mid', 100, 210), ('far', 210, 352)]:
                items = [k for x,z,k,name in pts if name.startswith(('lantern_hook_', 'lantern_detour_'))
                         and lo <= abs(complex(x,z)) < hi]
                if items:
                    counts[ring].append(mean(k in PREMIUM for k in items))
    print('mean', ' '.join('%s=%.3f' % (k,mean(v)) for k,v in counts.items()))
    print('16m=%.4f' % mean(waves[16]), 'peak', max((round(mean(v),4), m) for m,v in waves.items()))


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('files', nargs='+')
    ap.add_argument('--start', type=int, default=0)
    ap.add_argument('--count', type=int, default=16)
    ap.add_argument('--n', type=int, default=24)
    ap.add_argument('--view', type=float, default=1.)
    ap.add_argument('--csv', help='Paired per-map report for two layouts')
    ap.add_argument('--straight', action='store_true', help='Notice sites but do not follow them')
    ap.add_argument('--front', action='store_true', help='Road walkers choose the root facing the ship door')
    args = ap.parse_args()
    if min(args.n, args.count) < 1 or not 0 < args.view <= 1.2:
        ap.error('positive sample size and view in (0, 1.2] required')
    if args.csv and len(args.files) != 2:
        ap.error('--csv needs control and trial files')
    base = None
    for path in args.files:
        print(path)
        spatial(path, args.start, args.count)
        results = run(path, args.start, args.count, args.n, args.view, args.straight, args.front)
        show(results)
        predict(results, path)
        if base is None:
            base = results
        else:
            paired_interval(base, results)
    if args.csv:
        metrics = ['post15', 'hits', 'gap90', 'tail', 'chain']
        with open(args.csv, 'w', newline='') as out:
            writer = csv.writer(out, lineterminator='\n')
            writer.writerow(['seed'] + [m+'_'+arm for m in metrics for arm in ('old','new')])
            for seed in sorted(set(k[1] for k in base)):
                pair = [summarize([r for (g,k), rows in batch.items() if k == seed for r in rows])
                        for batch in (base, results)]
                writer.writerow([seed] + [round(x[m], 4) for m in metrics for x in pair])
