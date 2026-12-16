"""Offline full-space clustering & boundary audit for data/liquid_archetypes.json.

Pure Python 3.14 stdlib implementation (no numpy/sklearn required).
Generates 8,000 deterministic full-space test vectors covering:
  - In-game canonical recipes, double mixes, and triple mixes (mortar & alchemy)
  - Diluted (0.10-0.35), normal (0.40-0.85), high (0.85-1.15), and distilled
    ultra-concentrated (1.20-2.40 on unbounded damage_strength/heal_fraction,
    0.85-1.0 saturated on bounded channels)
  - Random 1-prop, 2-prop, 3-prop, and 4-to-6-prop wild mixes across all 17 properties

Runs pure-Python K-Means++ on far/uncovered points and over-broad archetypes,
and writes a structured JSON audit report (default: tools/liquid_namer/audit_round1.json).

Run:
    python3 tools/liquid_namer/cluster_audit.py
"""

from __future__ import annotations

import argparse
import json
import math
import random
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from tools.liquid_namer.build_db import CANONICAL_RECIPES
from tools.liquid_namer.metric import (
    PROPERTY_ORDER,
    ArchetypeIndex,
    dict_to_vec,
    vec_to_dict,
)

DEFAULT_DB_PATH = REPO_ROOT / "data" / "liquid_archetypes.json"
DEFAULT_OUT_PATH = REPO_ROOT / "tools" / "liquid_namer" / "audit_round1.json"

UNBOUNDED_PROPS = {"damage_strength", "heal_fraction"}
FAR_THRESHOLD = 0.72
AMBIGUOUS_MARGIN = 0.06


def _sq_euclid(a: Sequence[float], b: Sequence[float]) -> float:
    return sum((x - y) * (x - y) for x, y in zip(a, b))


def _vec_mean(vecs: Sequence[Sequence[float]], dim: int) -> tuple[float, ...]:
    n = len(vecs)
    if n == 0:
        return (0.0,) * dim
    inv = 1.0 / n
    return tuple(sum(v[i] for v in vecs) * inv for i in range(dim))


def _distill_vec(
    vec: Sequence[float],
    factor: float,
    property_order: Sequence[str] = PROPERTY_ORDER,
) -> tuple[float, ...]:
    """Simulate distiller concentration: unbounded channels scale freely, bounded cap at 1.0."""
    out: list[float] = []
    for prop, val in zip(property_order, vec):
        if val <= 0.0:
            out.append(0.0)
        elif prop in UNBOUNDED_PROPS:
            out.append(min(2.40, val * factor))
        else:
            out.append(min(1.0, val * factor))
    return tuple(out)


def _sample_conc(rng: random.Random, prop: str, regime: str) -> float:
    if regime == "diluted":
        return rng.uniform(0.10, 0.35)
    if regime == "normal":
        return rng.uniform(0.40, 0.85)
    if regime == "high":
        if prop in UNBOUNDED_PROPS:
            return rng.uniform(0.85, 1.15)
        return rng.uniform(0.85, 1.00)
    # distilled / ultra
    if prop in UNBOUNDED_PROPS:
        return rng.uniform(1.20, 2.40)
    return rng.uniform(0.85, 1.00)


def generate_test_vectors(
    total_count: int = 8000,
    seed: int = 20261208,
    property_order: Sequence[str] = PROPERTY_ORDER,
) -> list[tuple[str, tuple[float, ...]]]:
    """Generate 8,000 deterministic full-space test vectors tagged by bucket."""
    rng = random.Random(seed)
    dim = len(property_order)
    samples: list[tuple[str, tuple[float, ...]]] = []

    recipe_ids = sorted(CANONICAL_RECIPES.keys())
    recipe_vecs = {
        rid: dict_to_vec(CANONICAL_RECIPES[rid]["effects"], property_order)
        for rid in recipe_ids
    }

    # 1. Canonical recipes + diluted & distilled single-recipe variations (250)
    for rid in recipe_ids:
        samples.append(("canonical", recipe_vecs[rid]))
    while len(samples) < 250:
        rid = rng.choice(recipe_ids)
        base = recipe_vecs[rid]
        if rng.random() < 0.45:
            scale = rng.uniform(0.20, 0.80)
            v = tuple(x * scale for x in base)
        else:
            factor = rng.uniform(1.15, 2.60)
            v = _distill_vec(base, factor, property_order)
        samples.append(("canonical_variant", v))

    # 2. In-game double mixes of canonical liquids (1,400)
    all_pairs = [
        (recipe_ids[i], recipe_ids[j])
        for i in range(len(recipe_ids))
        for j in range(i + 1, len(recipe_ids))
    ]
    ratios = (0.25, 0.35, 0.50, 0.65, 0.75)
    target_after_double = 250 + 1400
    # Guarantee every in-game pair is sampled at 50/50 first
    for r1, r2 in all_pairs:
        v1, v2 = recipe_vecs[r1], recipe_vecs[r2]
        mix = tuple(0.5 * a + 0.5 * b for a, b in zip(v1, v2))
        samples.append(("double_mix", mix))
    while len(samples) < target_after_double:
        r1, r2 = rng.choice(all_pairs)
        w = rng.choice(ratios) if rng.random() < 0.6 else rng.uniform(0.15, 0.85)
        v1, v2 = recipe_vecs[r1], recipe_vecs[r2]
        mix = tuple(w * a + (1.0 - w) * b for a, b in zip(v1, v2))
        if rng.random() < 0.25:
            mix = _distill_vec(mix, rng.uniform(1.25, 2.50), property_order)
        samples.append(("double_mix", mix))

    # 3. In-game triple mixes of canonical liquids (1,350)
    target_after_triple = target_after_double + 1350
    while len(samples) < target_after_triple:
        r1, r2, r3 = rng.sample(recipe_ids, 3)
        w1, w2, w3 = rng.random(), rng.random(), rng.random()
        s = w1 + w2 + w3
        w1, w2, w3 = w1 / s, w2 / s, w3 / s
        v1, v2, v3 = recipe_vecs[r1], recipe_vecs[r2], recipe_vecs[r3]
        mix = tuple(w1 * a + w2 * b + w3 * c for a, b, c in zip(v1, v2, v3))
        if rng.random() < 0.22:
            mix = _distill_vec(mix, rng.uniform(1.30, 2.40), property_order)
        samples.append(("triple_mix", mix))

    # 4. Random 1-prop across all 17 properties & regimes (1,000)
    regimes = ("diluted", "normal", "high", "distilled")
    regime_weights = (0.25, 0.35, 0.20, 0.20)
    target_after_1p = target_after_triple + 1000
    while len(samples) < target_after_1p:
        idx = rng.randrange(dim)
        prop = property_order[idx]
        regime = rng.choices(regimes, weights=regime_weights, k=1)[0]
        v = [0.0] * dim
        v[idx] = _sample_conc(rng, prop, regime)
        samples.append(("rand_1prop", tuple(v)))

    # 5. Random 2-prop across all 17 properties & regimes (1,600)
    target_after_2p = target_after_1p + 1600
    while len(samples) < target_after_2p:
        i1, i2 = rng.sample(range(dim), 2)
        regime = rng.choices(regimes, weights=regime_weights, k=1)[0]
        v = [0.0] * dim
        v[i1] = _sample_conc(rng, property_order[i1], regime)
        v[i2] = _sample_conc(rng, property_order[i2], regime)
        samples.append(("rand_2prop", tuple(v)))

    # 6. Random 3-prop across all 17 properties & regimes (1,200)
    target_after_3p = target_after_2p + 1200
    while len(samples) < target_after_3p:
        idxs = rng.sample(range(dim), 3)
        regime = rng.choices(regimes, weights=(0.28, 0.40, 0.18, 0.14), k=1)[0]
        v = [0.0] * dim
        for idx in idxs:
            v[idx] = _sample_conc(rng, property_order[idx], regime)
        samples.append(("rand_3prop", tuple(v)))

    # 7. Random 4-to-6-prop wild mixes across all 17 properties (remaining -> 8,000)
    while len(samples) < total_count:
        k = rng.choice((4, 5, 6))
        idxs = rng.sample(range(dim), k)
        regime = rng.choices(regimes, weights=(0.30, 0.42, 0.16, 0.12), k=1)[0]
        v = [0.0] * dim
        for idx in idxs:
            v[idx] = _sample_conc(rng, property_order[idx], regime)
        samples.append(("rand_4_6prop", tuple(v)))

    return samples[:total_count]


def kmeans_pp(
    points: Sequence[tuple[float, ...]],
    k: int,
    max_iter: int = 18,
    seed: int = 42,
) -> tuple[list[tuple[float, ...]], list[int]]:
    """Pure-Python K-Means++ clustering on 17D vectors."""
    n = len(points)
    if n == 0 or k <= 0:
        return [], []
    k = min(k, n)
    dim = len(points[0])
    rng = random.Random(seed)

    # K-Means++ initialization
    centroids: list[tuple[float, ...]] = [points[rng.randrange(n)]]
    min_sq = [_sq_euclid(p, centroids[0]) for p in points]

    for _ in range(1, k):
        total_sq = sum(min_sq)
        if total_sq <= 1e-12:
            centroids.append(points[rng.randrange(n)])
            continue
        r = rng.random() * total_sq
        acc = 0.0
        chosen = n - 1
        for idx, d2 in enumerate(min_sq):
            acc += d2
            if acc >= r:
                chosen = idx
                break
        c_new = points[chosen]
        centroids.append(c_new)
        for idx, p in enumerate(points):
            d2 = _sq_euclid(p, c_new)
            if d2 < min_sq[idx]:
                min_sq[idx] = d2

    assignments = [0] * n
    for _ in range(max_iter):
        changed = False
        sums = [[0.0] * dim for _ in range(k)]
        counts = [0] * k

        for idx, p in enumerate(points):
            best_c = 0
            best_d2 = _sq_euclid(p, centroids[0])
            for c_idx in range(1, k):
                d2 = _sq_euclid(p, centroids[c_idx])
                if d2 < best_d2:
                    best_d2 = d2
                    best_c = c_idx
            if assignments[idx] != best_c:
                assignments[idx] = best_c
                changed = True
            counts[best_c] += 1
            s_row = sums[best_c]
            for d in range(dim):
                s_row[d] += p[d]

        for c_idx in range(k):
            cnt = counts[c_idx]
            if cnt > 0:
                inv = 1.0 / cnt
                centroids[c_idx] = tuple(x * inv for x in sums[c_idx])

        if not changed:
            break

    return centroids, assignments


def _percentile(sorted_vals: Sequence[float], q: float) -> float:
    if not sorted_vals:
        return 0.0
    pos = q * (len(sorted_vals) - 1)
    lo = int(math.floor(pos))
    hi = min(len(sorted_vals) - 1, lo + 1)
    frac = pos - lo
    return sorted_vals[lo] * (1.0 - frac) + sorted_vals[hi] * frac


def run_audit(db_path: Path, out_path: Path, total_vectors: int = 8000) -> dict[str, Any]:
    with db_path.open("r", encoding="utf-8") as f:
        db = json.load(f)

    property_order = tuple(db["property_order"])
    index = ArchetypeIndex(db)

    # 1. Exact recipe match check
    recipe_matched = 0
    recipe_failures: list[dict[str, Any]] = []
    for rid, spec in CANONICAL_RECIPES.items():
        q = dict_to_vec(spec["effects"], property_order)
        best, dist, second, sdist, margin = index.classify_vec(q)
        if best["id"] == rid and best["names"]["zh_CN"] == spec["zh_CN"]:
            recipe_matched += 1
        else:
            recipe_failures.append(
                {
                    "recipe_id": rid,
                    "expected_zh": spec["zh_CN"],
                    "got_id": best["id"],
                    "got_zh": best["names"]["zh_CN"],
                    "dist": round(dist, 4),
                    "second_id": second["id"] if second else None,
                    "margin": round(margin, 4),
                }
            )
    recipe_exact_match_rate = recipe_matched / max(1, len(CANONICAL_RECIPES))

    # 2. Generate & classify 8,000 full-space test vectors
    test_samples = generate_test_vectors(total_count=total_vectors, property_order=property_order)

    all_dists: list[float] = []
    bucket_dists: dict[str, list[float]] = defaultdict(list)
    bucket_far: dict[str, int] = defaultdict(int)
    bucket_ambig: dict[str, int] = defaultdict(int)

    far_records: list[dict[str, Any]] = []
    ambig_records: list[dict[str, Any]] = []
    arch_points: dict[str, list[tuple[tuple[float, ...], float]]] = defaultdict(list)

    for bucket, vec in test_samples:
        best, dist, second, sdist, margin = index.classify_vec(vec)
        all_dists.append(dist)
        bucket_dists[bucket].append(dist)
        arch_points[best["id"]].append((vec, dist))

        if dist > FAR_THRESHOLD:
            bucket_far[bucket] += 1
            far_records.append(
                {
                    "bucket": bucket,
                    "vec": vec,
                    "best_id": best["id"],
                    "best_zh": best["names"]["zh_CN"],
                    "dist": dist,
                }
            )
        if margin < AMBIGUOUS_MARGIN and second is not None:
            bucket_ambig[bucket] += 1
            ambig_records.append(
                {
                    "bucket": bucket,
                    "vec": vec,
                    "best_id": best["id"],
                    "best_zh": best["names"]["zh_CN"],
                    "best_dist": dist,
                    "second_id": second["id"],
                    "second_zh": second["names"]["zh_CN"],
                    "second_dist": sdist,
                    "margin": margin,
                }
            )

    sorted_dists = sorted(all_dists)
    n_total = len(all_dists)
    summary = {
        "total_archetypes": len(db["archetypes"]),
        "total_anchors": sum(len(a["anchors"]) for a in db["archetypes"]),
        "test_vector_count": n_total,
        "recipe_exact_match_rate": round(recipe_exact_match_rate, 4),
        "recipe_matched": recipe_matched,
        "recipe_total": len(CANONICAL_RECIPES),
        "mean_nearest_dist": round(sum(all_dists) / n_total, 4),
        "p50_dist": round(_percentile(sorted_dists, 0.50), 4),
        "p90_dist": round(_percentile(sorted_dists, 0.90), 4),
        "p95_dist": round(_percentile(sorted_dists, 0.95), 4),
        "far_threshold": FAR_THRESHOLD,
        "far_point_count": len(far_records),
        "far_point_ratio": round(len(far_records) / n_total, 4),
        "ambiguous_margin_threshold": AMBIGUOUS_MARGIN,
        "boundary_ambiguous_count": len(ambig_records),
        "boundary_ambiguous_ratio": round(len(ambig_records) / n_total, 4),
        "bucket_stats": {
            b: {
                "count": len(ds),
                "mean_dist": round(sum(ds) / len(ds), 4),
                "p90_dist": round(_percentile(sorted(ds), 0.90), 4),
                "far_ratio": round(bucket_far[b] / len(ds), 4),
                "ambig_ratio": round(bucket_ambig[b] / len(ds), 4),
            }
            for b, ds in sorted(bucket_dists.items())
        },
    }

    # 3. Top 40 far / uncovered cluster centroids via K-Means++ on far points
    far_clusters: list[dict[str, Any]] = []
    if far_records:
        far_vecs = [r["vec"] for r in far_records]
        k_far = min(40, len(far_vecs))
        centroids, assignments = kmeans_pp(far_vecs, k=k_far, max_iter=18, seed=101)
        by_cluster: dict[int, list[int]] = defaultdict(list)
        for idx, cid in enumerate(assignments):
            by_cluster[cid].append(idx)

        for cid, member_idxs in by_cluster.items():
            c_vec = centroids[cid]
            c_best, c_dist, c_sec, c_sdist, c_margin = index.classify_vec(c_vec)
            mean_d = sum(far_records[i]["dist"] for i in member_idxs) / len(member_idxs)
            # Pick up to 3 representative samples closest to centroid
            rep_idxs = sorted(
                member_idxs,
                key=lambda i: _sq_euclid(far_records[i]["vec"], c_vec),
            )[:3]
            far_clusters.append(
                {
                    "cluster_size": len(member_idxs),
                    "mean_dist": round(mean_d, 4),
                    "centroid_dist": round(c_dist, 4),
                    "centroid": vec_to_dict(c_vec, property_order, eps=0.03),
                    "nearest_archetype": {
                        "id": c_best["id"],
                        "zh_CN": c_best["names"]["zh_CN"],
                        "en": c_best["names"]["en"],
                    },
                    "second_archetype": (
                        {
                            "id": c_sec["id"],
                            "zh_CN": c_sec["names"]["zh_CN"],
                            "dist": round(c_sdist, 4),
                        }
                        if c_sec
                        else None
                    ),
                    "sample_vectors": [
                        {
                            "bucket": far_records[i]["bucket"],
                            "dist": round(far_records[i]["dist"], 4),
                            "effects": vec_to_dict(far_records[i]["vec"], property_order, eps=0.02),
                        }
                        for i in rep_idxs
                    ],
                }
            )
        far_clusters.sort(key=lambda c: c["cluster_size"] * c["mean_dist"], reverse=True)
        far_clusters = far_clusters[:40]

    # 4. Top 40 boundary / ambiguous points (diversified across archetype pairs)
    ambig_records.sort(key=lambda r: r["margin"])
    top_ambiguous: list[dict[str, Any]] = []
    pair_counts: dict[tuple[str, str], int] = defaultdict(int)
    for rec in ambig_records:
        pair_key = tuple(sorted((rec["best_id"], rec["second_id"])))
        if pair_counts[pair_key] >= 2:
            continue
        pair_counts[pair_key] += 1
        top_ambiguous.append(
            {
                "bucket": rec["bucket"],
                "margin": round(rec["margin"], 5),
                "best_id": rec["best_id"],
                "best_zh": rec["best_zh"],
                "best_dist": round(rec["best_dist"], 4),
                "second_id": rec["second_id"],
                "second_zh": rec["second_zh"],
                "second_dist": round(rec["second_dist"], 4),
                "effects": vec_to_dict(rec["vec"], property_order, eps=0.02),
            }
        )
        if len(top_ambiguous) >= 40:
            break

    # 5. Top 25 over-broad / low-discrimination archetypes with 2-way sub-cluster centroids
    arch_by_id = {a["id"]: a for a in db["archetypes"]}
    overbroad: list[dict[str, Any]] = []
    for aid, pts in arch_points.items():
        if len(pts) < 10:
            continue
        vecs = [p[0] for p in pts]
        dists = [p[1] for p in pts]
        mean_d = sum(dists) / len(dists)
        center = _vec_mean(vecs, len(property_order))
        intra_var = sum(_sq_euclid(v, center) for v in vecs) / len(vecs)
        sub_centroids, sub_assign = kmeans_pp(vecs, k=2, max_iter=14, seed=202)
        sub_counts = [0, 0]
        for a in sub_assign:
            sub_counts[a] += 1
        arch_obj = arch_by_id[aid]
        overbroad.append(
            {
                "id": aid,
                "zh_CN": arch_obj["names"]["zh_CN"],
                "en": arch_obj["names"]["en"],
                "assigned_count": len(pts),
                "mean_dist": round(mean_d, 4),
                "p90_dist": round(_percentile(sorted(dists), 0.90), 4),
                "intra_variance": round(intra_var, 4),
                "score": round(mean_d + 0.6 * math.sqrt(intra_var), 4),
                "sub_clusters": [
                    {
                        "size": sub_counts[i],
                        "centroid": vec_to_dict(sub_centroids[i], property_order, eps=0.03),
                    }
                    for i in range(len(sub_centroids))
                ],
            }
        )
    overbroad.sort(key=lambda x: x["score"], reverse=True)
    overbroad = overbroad[:25]

    report = {
        "summary": summary,
        "recipe_failures": recipe_failures,
        "top_40_far_clusters": far_clusters,
        "top_40_boundary_ambiguous": top_ambiguous,
        "top_25_overbroad_archetypes": overbroad,
    }

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
        f.write("\n")

    return report


def main() -> None:
    parser = argparse.ArgumentParser(description="Cluster & boundary audit for liquid_archetypes.json")
    parser.add_argument("--db", type=Path, default=DEFAULT_DB_PATH, help="Path to liquid_archetypes.json")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT_PATH, help="Output audit JSON path")
    parser.add_argument("--samples", type=int, default=8000, help="Number of full-space test vectors")
    args = parser.parse_args()

    report = run_audit(args.db, args.out, total_vectors=args.samples)
    s = report["summary"]
    print(f"Audit complete -> {args.out}")
    print(
        f"  Archetypes: {s['total_archetypes']}, Anchors: {s['total_anchors']}, "
        f"Recipes: {s['recipe_matched']}/{s['recipe_total']} ({s['recipe_exact_match_rate']*100:.1f}%)"
    )
    print(
        f"  Mean dist: {s['mean_nearest_dist']:.4f} | P50: {s['p50_dist']:.4f} | "
        f"P90: {s['p90_dist']:.4f} | P95: {s['p95_dist']:.4f}"
    )
    print(
        f"  Far ratio (>{s['far_threshold']}): {s['far_point_ratio']*100:.2f}% ({s['far_point_count']}/{s['test_vector_count']}) | "
        f"Ambiguous (<{s['ambiguous_margin_threshold']}): {s['boundary_ambiguous_ratio']*100:.2f}% ({s['boundary_ambiguous_count']}/{s['test_vector_count']})"
    )


if __name__ == "__main__":
    main()
