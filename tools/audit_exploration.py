"""Static world A survey. No behavior model. See docs/encounter-distribution.md."""
import argparse
import cmath
import csv
import json
import math
import random
from collections import defaultdict
from statistics import mean


def quantile(xs, q):
    return sorted(xs)[math.ceil(q * len(xs)) - 1]


def intervals(a, b, sites, radius):
    """Exact intersection of each site's disk with segment AB, in metres."""
    length = abs(b - a)
    direction = (b - a).conjugate() / length
    result = []
    for point, family in sites:
        local = (point - a) * direction
        if abs(local.imag) >= radius or not -radius < local.real < length + radius:
            continue
        half = math.sqrt(radius**2 - local.imag**2)
        left, right = max(0., local.real - half), min(length, local.real + half)
        if right > left:
            result.append((left, right, family))
    return sorted(result)


def measure(length, spans):
    """Length of union and largest empty interval, including route endpoints."""
    total = end = longest = 0.
    for left, right, _ in spans:
        longest = max(longest, left - end)
        total += max(0., right - max(left, end))
        end = max(end, right)
    return total, max(longest, length - end)


def survey(data, radius, rays):
    families = data['catalog']
    sites, tier, counts = [], [[], [], []], defaultdict(int)
    for x, z, kind, name in data['points']:
        p = complex(x, z)
        family = families[kind]
        counts['resources'] += int(kind.startswith('mat_'))
        counts['chests'] += int(kind == 'chest')
        if family not in ('basic', 'night') and name != 'DoorwayStarterChest':
            sites.append((p, family))
        if name.startswith(('lantern_hook_', 'lantern_detour_', 'off_lantern_')):
            band = int(abs(p) >= 100) + int(abs(p) >= 210)
            tier[band].append(family in ('special', 'night'))

    # Each edge is counted once for coverage. For continuous gaps, concatenate
    # intervals on every complete root-to-leaf route, retaining branch seams.
    lamps = [complex(x, z) for x, z, _ in data['nodes']]
    parents = [int(n[2]) for n in data['nodes']]
    internal = set(parents)
    paths, depths, longest, opening, diverse = [], [], [], [], []
    roads = visible = 0.
    phase, flags = [], []
    for i, parent in enumerate(parents):
        if parent < 0:
            paths.append((0., []))
            depths.append(0)
            flags.append(None)
            continue
        a, b = lamps[parent], lamps[i]
        length = abs(b - a)
        local = intervals(a, b, sites, radius)
        covered, _ = measure(length, local)
        roads += length
        visible += covered
        offset, previous = paths[parent]
        path = previous + [(l+offset, r+offset, f) for l,r,f in local]
        paths.append((offset+length, path))
        depth = depths[parent]+1
        depths.append(depth)
        # Does the previous edge, or counting every k lamps, predict coverage?
        flags.append(covered >= length / 2)
        phase.append((int(abs((a+b)/2)//100), depth, flags[parent], flags[i]))
        if parents[parent] < 0:
            # Something further along this first branch, outside the root disk.
            opening.append(any(left > 0 for left, _, _ in local))
        if i not in internal:
            longest.append(measure(offset+length, path)[1])
            if offset+length >= 80:
                diverse.append(len({f for left, _, f in path if left < 80}) >= 2)

    # Stratified Monte Carlo over directions, same angles for paired maps.
    # Straight transects measure spatial coverage, not walkable routes.
    rng = random.Random(int(data['seed']) ^ 0x52415953)
    ray_covered, ray_gap = [], []
    for k in range(rays):
        direction = cmath.exp(1j * math.tau * (k+rng.random()) / rays)
        spans = intervals(20*direction, 240*direction, sites, radius)
        covered, gap = measure(220., spans)
        ray_covered.append(covered / 220.)
        ray_gap.append(gap)
    # Axis-aligned lattice strength. Take magnitude before pooling maps.
    waves = []
    for period in range(6, 49):
        w = math.tau * 1j / period
        waves.append(mean(abs(sum(cmath.exp(w*p[axis]) for p in data['points']))
                          / len(data['points']) for axis in (0, 1)))
    return dict(road=visible/roads, gap90=quantile(longest, .90), opening=mean(opening),
                variety80=mean(diverse), radial=mean(ray_covered),
                radial90=quantile(ray_gap, .90), near=mean(tier[0]), mid=mean(tier[1]),
                far=mean(tier[2]), peak=max(waves), grid16=waves[10], **counts), phase


def continuation(spans, length, threat_count):
    """First entries only. Merge a group within 12 m of its first member.
    A two-step chain needs a full 96 m of observation from its origin.
    """
    starts, kinds, seen = [], [], set()
    for start, _, site in spans:
        if site in seen:
            continue
        seen.add(site)
        if not starts or start - starts[-1] >= 12:
            starts.append(start)
            kinds.append(0)
        kinds[-1] |= 1 if site < threat_count else 2
    links, mixed, chains = [], [], []
    for i, origin in enumerate(starts):
        if origin + 48 > length:
            break
        linked = i+1 < len(starts) and starts[i+1]-origin <= 48
        links.append(linked)
        mixed.append(linked and (kinds[i] | kinds[i+1]) == 3)
        if origin + 96 <= length:
            chains.append(linked and i+2 < len(starts) and starts[i+2]-starts[i+1] <= 48)
    return links, mixed, chains


def encounter_survey(data, radius, rays):
    threats, rewards = [], []
    bins = [0, 0, 0]
    for x, z, kind, name in data['points']:
        family = data['catalog'][kind]
        p = complex(x, z)
        if family in ('cache', 'spring') and name != 'DoorwayStarterChest':
            rewards.append(p)
        if family in ('wildlife', 'elite', 'ruin'):
            threats.append(p)
            bins[int(abs(p) >= 100) + int(abs(p) >= 210)] += 1
    sites = [(p, i) for i,p in enumerate(threats + rewards)]
    lamps = [complex(x,z) for x,z,_ in data['nodes']]
    parents = [int(n[2]) for n in data['nodes']]
    internal = set(parents)
    paths, depths, flags, phase = [], [], [], []
    longest, road_links, first = [], [], []
    mixed_links, chains = [], []
    # Root-to-leaf branches can end after a single lamp. Report all and
    # long walks separately. A creature seen on two edges is still one.
    counts, walks, gaps, opening = [], [], [], []
    road = covered = crowded = 0.
    for i,parent in enumerate(parents):
        if parent < 0:
            depths.append(0)
            paths.append((0., []))
            flags.append(None)
            continue
        a, b = lamps[parent], lamps[i]
        length = abs(b-a)
        local = intervals(a, b, sites, radius)
        amount = measure(length, local)[0]
        road += length
        covered += amount
        # Fixed 12 m crowding proxy, independent of the survey radius.
        events = []
        for l,r,k in intervals(a,b,sites[:len(threats)],12.):
            events.extend([(l,1), (r,-1)])
        active, last = 0, 0.
        for t,change in sorted(events):
            if active >= 2:
                crowded += t-last
            active += change
            last = t
        offset, prefix = paths[parent]
        spans = prefix + [(l+offset,r+offset,k) for l,r,k in local]
        paths.append((offset+length, spans))
        depths.append(depths[parent]+1)
        flags.append(amount >= length/2)
        phase.append((int(abs((a+b)/2)//100), depths[i], flags[parent], flags[i]))
        if parents[parent] < 0:
            first.append(any(l > 0 for l,_,_ in local))
        if i not in internal:
            enemy_spans = [s for s in spans if s[2] < len(threats)]
            counts.append(len({s[2] for s in enemy_spans}))
            if offset+length >= 150:
                walks.append(counts[-1])
                gaps.append(measure(offset+length, enemy_spans)[1])
                opening.append(any(l <= 80 for l, _, _ in enemy_spans))
            longest.append(measure(offset+length, spans)[1])
            links, mixed, triples = continuation(spans, offset+length, len(threats))
            road_links.extend(links)
            mixed_links.extend(mixed)
            chains.extend(triples)
    rng = random.Random(int(data['seed']) ^ 0x52415953)
    ray_cover, ray_gap, ray_links = [], [], []
    # Include the outer belt. Each pair of maps gets the same transects.
    stop = float(data['radius']) - 5.
    for k in range(rays):
        direction = cmath.exp(1j*math.tau*(k+rng.random())/rays)
        spans = intervals(20*direction, stop*direction, sites, radius)
        amount, gap = measure(stop-20, spans)
        ray_cover.append(amount/(stop-20))
        ray_gap.append(gap)
        ray_links.extend(continuation(spans, stop-20, len(threats))[0])
    limits = (0.,100.,210.,float(data['radius']))
    densities = [v*10000/(math.pi*(limits[i+1]**2-limits[i]**2)) for i,v in enumerate(bins)]
    return dict(road=covered/road, road_gap=quantile(longest,.9),
                road_link=mean(road_links or [0]), first=mean(first), double12=crowded/road,
                per_path=mean(counts), sparse=mean(n <= 1 for n in counts),
                per_long=mean(walks), sparse150=mean(n <= 1 for n in walks),
                zero150=mean(n == 0 for n in walks), early80=mean(opening),
                enemy_gap=quantile(gaps, .9), mixed_link=mean(mixed_links or [0]), chain3=mean(chains or [0]),
                radial=mean(ray_cover), radial_gap=quantile(ray_gap,.9), ray_link=mean(ray_links or [0]),
                inner=densities[0], middle=densities[1], outer=densities[2],
                enemies=len(threats), rewards=len(rewards), springs=len(data.get("springs", [])),
                slope_ok=int(densities[0] < densities[1] < densities[2]),
                rim_higher=int(densities[0] < densities[2]),
                nearby=mean(any(abs(q-p) <= 36 for q in threats) for p in rewards),
                near_base=sum(abs(p) < 32 for p in threats)), phase


def lamp_skill(maps, period):
    # Compare a radial-band-only forecast to one that also sees depth mod k.
    # Cross-fit on disjoint seed halves. Shrink cells by 20 pseudo-observations.
    baseline = extended = 0.
    for fold in range(2):
        train, test = [], []
        for i, items in enumerate(maps):
            (train if i % 2 == fold else test).extend(items)
        grouped = defaultdict(list)
        for band, depth, prev, y in train:
            if not period and prev is None:
                continue
            grouped[band].append(y)
            grouped[band, depth % period if period else prev].append(y)
        forecasts = {}
        for band, depth, prev, y in test:
            if not period and prev is None:
                continue
            key = (band, depth % period if period else prev)
            if key not in forecasts:
                p = (1 + sum(grouped[band])) / (2 + len(grouped[band]))
                q = (20*p + sum(grouped[key])) / (20 + len(grouped[key]))
                forecasts[key] = (p, q)
            p, q = forecasts[key]
            baseline += (y-p)**2
            extended += (y-q)**2
    return 1 - extended/baseline


def load(path, first, count):
    selected = {}
    with open(path) as file:
        for line in file:
            data = json.loads(line)
            seed = int(data['seed'])
            if first <= (seed - 905217)//7919 < first + count:
                if seed in selected:
                    raise ValueError('duplicate map')
                selected[seed] = data
    if set(selected) != {905217+i*7919 for i in range(first, first+count)}:
        raise ValueError('missing map in requested range')
    return selected


def run(args):
    metric = encounter_survey if args.encounters else survey
    source = [load(path, args.first, args.count) for path in (args.before, args.after)]
    rows = []
    phases = [[], []]
    for seed in sorted(source[0]):
        a, b = (maps[seed] for maps in source)
        if any(a[key] != b[key] for key in ('nodes', 'water', 'radius', 'catalog')):
            raise ValueError(f'geometry or category mismatch on {seed}')
        row = {'seed': seed}
        for arm, data in enumerate((a, b)):
            stats, phase = metric(data, args.radius, args.rays)
            phases[arm].append(phase)
            for key, value in stats.items():
                row[key + ('_old', '_new')[arm]] = value
        rows.append(row)
    if args.csv:
        with open(args.csv, 'w', newline='') as file:
            writer = csv.DictWriter(file, fieldnames=rows[0], lineterminator='\n')
            writer.writeheader()
            writer.writerows({k: round(v, 5) for k,v in r.items()} for r in rows)
    # Paired bootstrap, never resample individual rays or branches as maps.
    rng = random.Random(921)
    draws = [rng.choices(range(args.count), k=args.count) for _ in range(4000)]
    for key in stats:
        before, after = ([r[key+'_'+arm] for r in rows] for arm in ('old', 'new'))
        delta = [y-x for x,y in zip(before, after)]
        samples = [sum(delta[j] for j in ix)/len(ix) for ix in draws]
        print(f'{key:10} {mean(before):.4f} -> {mean(after):.4f}  '
              f'delta={mean(delta):+.4f} [{quantile(samples, .025):+.4f}, '
              f'{quantile(samples, .975):+.4f}] positive={sum(x>0 for x in delta)}')
    for k in (2, 3, 4, 0):
        name = f'period {k}' if k else 'previous'
        print(f'{name} skill: {lamp_skill(phases[0], k):+.3%} -> {lamp_skill(phases[1], k):+.3%}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('before')
    parser.add_argument('after')
    parser.add_argument('--first', type=int, default=64)
    parser.add_argument('--count', type=int, default=32)
    parser.add_argument('--radius', type=float, default=12.)
    parser.add_argument('--rays', type=int, default=128)
    parser.add_argument('--encounters', action='store_true', help='Random rewards and enemy spawns only')
    parser.add_argument('--csv')
    opts = parser.parse_args()
    if opts.count < 2 or opts.rays < 1 or not 0 < opts.radius < 100:
        parser.error('need two or more maps, positive rays and radius in (0,100)')
    run(opts)
