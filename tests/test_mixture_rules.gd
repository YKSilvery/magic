# godot --headless --script res://tests/test_mixture_rules.gd
extends SceneTree

const Mix = preload("res://scripts/data/mixture.gd")
var failures := 0
var checks := 0

func _initialize() -> void:
	ItemDatabase.ensure_init()
	test_pouring()
	test_carrier_channels()
	test_chemical_rules()
	test_catalysts_and_precision()
	test_gameplay_deposit()
	test_compatibility()
	print("Mixture rules: %d passed, %d failed" % [checks - failures, failures])
	quit(1 if failures else 0)

func expect(condition: bool, message: String) -> void:
	checks += 1
	print("[PASS] " if condition else "[FAIL] ", message)
	if not condition:
		failures += 1

func same_parts(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for id in a:
		if not b.has(id) or not is_equal_approx(a[id], b[id]):
			return false
	return true

func test_pouring() -> void:
	var jar := ItemInstance.new("wood_bowl", 1, 100, {"fuel": 1.0, "gel_paste": 3.0})
	var vial := ItemInstance.new("glass_vial")
	var before := jar.get_total_mass() + vial.get_total_mass()
	var sample := Mix.sample(jar.contents, 0.2)
	expect(same_parts(sample, {"fuel": 0.05, "gel_paste": 0.15}) and jar.get_contents_total_units() == 4.0, "sampling has no side effects")
	var accepted := jar.transfer_to(vial, 1000)
	var cap := vial.get_container_capacity()
	expect(same_parts(accepted, {"fuel": cap * 0.25, "gel_paste": cap * 0.75}), "capacity-limited pour keeps composition")
	expect(is_equal_approx(jar.get_contents_total_units(), 4.0 - cap), "unaccepted units stay in the source")
	expect(is_equal_approx(before, jar.get_total_mass() + vial.get_total_mass()), "both vessels conserve carried mass")
	expect(jar.transfer_to(vial, 1).is_empty() and jar.transfer_to(jar, 2).is_empty(), "full destination and same-channel self-transfer are no-ops")
	var original := vial.contents.duplicate()
	accepted.clear()
	expect(same_parts(original, vial.contents), "returned transfer data is independent of storage")
	var trace := {"A": 0.000000003, "B": 0.000000001}
	var all := Mix.take(trace, INF)
	expect(trace.is_empty() and all.size() == 2 and is_equal_approx(Mix.total(all), 0.000000004), "a complete pour includes trace solutes")
	var keep := {"A": 1.0}
	expect(Mix.add(keep, {"B": NAN}, 4).is_empty() and Mix.take(keep, -1).is_empty() and keep == {"A": 1.0}, "invalid amounts cannot corrupt a vessel")

func test_carrier_channels() -> void:
	# The only coating capacity in this test belongs to the temporary definition change.
	var def := ItemDatabase.get_item("mat_wood")
	var saved := def.channel_capacities
	def.channel_capacities = {"coating": 0.5}
	var coated := ItemInstance.new("mat_wood", 2)
	var other := ItemInstance.new("mat_wood", 2)
	var unchanged := {"fuel": 1.0, "gel_paste": 1.0}
	var accepted := coated.add_mixture(unchanged, "coating")
	expect(same_parts(accepted, {"fuel": 0.5, "gel_paste": 0.5}) and unchanged.size() == 2, "one supported coating per carrier with bounded capacity")
	expect(coated.contents.is_empty() and other.surface_channels.is_empty(), "surface and interior stores and separate instances are isolated")
	expect(coated.add_mixture({"fuel": 1.0}).is_empty() and other.add_mixture({"fuel": 1.0}, "secret").is_empty(), "unsupported channels cannot be filled")
	coated.states = {"wet": {"remaining": 1.0, "action_multipliers": {"cut": 0.4}}, "marked": {"strength": 1}}
	expect(not coated.can_stack_with(other), "state-bearing or coated items do not merge into a clean stack")
	var before := coated.get_total_mass()
	var piece := coated.duplicate_split(1)
	expect(same_parts(piece.get_channel_parts("coating"), {"fuel": 0.25, "gel_paste": 0.25}) and is_equal_approx(before, piece.get_total_mass() + coated.get_total_mass()), "splitting a carrier divides substances and conserves mass")
	piece.states.wet.action_multipliers.cut = 0.9
	piece.advance_states(0.6)
	expect(is_equal_approx(coated.states.wet.remaining, 1.0) and is_equal_approx(coated.states.wet.action_multipliers.cut, 0.4), "nested mutable state is not shared by split stacks")
	expect(piece.advance_states(0.5) and not piece.states.has("wet") and piece.states.has("marked"), "only expired timed instance states are removed")
	var bowl := ItemInstance.new("wood_bowl")
	piece.transfer_to(bowl, INF, "coating")
	expect(piece.surface_channels.is_empty() and same_parts(bowl.contents, {"fuel": 0.25, "gel_paste": 0.25}), "coating can transfer into a separate internal store")
	expect(coated.get_channel_parts("coating").size() == 2, "clearing a split coating leaves the original intact")
	def.channel_capacities = saved
	var station := ItemInstance.new("alchemy_workbench")
	expect(station.get_channel_capacity() == 8.0 and station.get_container_capacity() == 0.0, "alchemy workbench has an independent working chamber")
	var mortar := ItemInstance.new("stone_mortar")
	expect(mortar.get_channel_capacity() == 5.0 and mortar.get_container_capacity() == 5.0, "stone mortar is a 5.0-unit portable container mortar")

func test_chemical_rules() -> void:
	var neutralize := {"id": "neutralize", "inputs": {"acid": 1.0, "base": 1.0}, "outputs": {"neutral": 1.0}}
	var solution := {"base": 0.25, "acid": 0.75}
	var neutral_mass := {"acid": 1.0, "base": 1.0, "neutral": 2.0}
	Mix.react(solution, [neutralize], 2.0, neutral_mass)
	expect(same_parts(solution, {"acid": 0.5, "neutral": 0.25}), "Partial neutralization consumes the limiting reagent and leaves the excess")
	solution["base"] = 0.5
	Mix.react(solution, [neutralize], 2.0, neutral_mass)
	expect(same_parts(solution, {"neutral": 0.75}), "Balanced neutralization leaves only its mass-conserving product")
	var units := {"A": 1.0, "B": 1.0, "C": 2.0, "D": 1.0}
	var make_c := {"id": "make_c", "priority": 9, "inputs": {"A": 1.0, "B": 1.0}, "outputs": {"C": 1.0}}
	var split_c := {"id": "split_c", "priority": 1, "inputs": {"C": 1.0}, "outputs": {"D": 2.0}}
	var jar := {"A": 2.0, "B": 1.0}
	var report := Mix.react(jar, [split_c, make_c], 4, units)
	expect(report.ok and report.applied[0].id == "make_c" and same_parts(jar, {"A": 1.0, "D": 2.0}), "higher-priority reaction runs first and later rules can consume products")
	var reverse := {"B": 1.0, "A": 2.0}
	Mix.react(reverse, [make_c, split_c], 4, units)
	expect(same_parts(reverse, jar), "rule and ingredient insertion order do not change results")
	var crowded := {"C": 1.0}
	Mix.react(crowded, [split_c], 1.5, units)
	expect(same_parts(crowded, {"C": 0.5, "D": 1.0}), "expansion is constrained by free volume and conserves physical mass")
	for bad in [{"id": "bad", "inputs": {"C": 1}, "outputs": {"D": 3}}, {"id": "bad", "inputs": {"A": -1}, "outputs": {"D": 1}}, {"id": "bad", "outputs": {"X": 1}}, make_c]:
		var original := {"A": 1.0, "B": 1.0}
		var rejected := Mix.react(original, [make_c, bad], 3, units)
		expect(not rejected.ok and same_parts(original, {"A": 1.0, "B": 1.0}), "reject invalid or duplicate reaction atomically")
	var loop := {"A": 1.0}
	var forward := {"id": "01", "inputs": {"A": 1}, "outputs": {"D": 1}}
	var backward := {"id": "02", "inputs": {"D": 1}, "outputs": {"A": 1}}
	report = Mix.react(loop, [backward, forward], 1, units)
	expect(report.applied.size() == 2 and same_parts(loop, {"A": 1.0}), "cyclic rules visit each priority/id once")

func test_catalysts_and_precision() -> void:
	var units := {"leaf": 1.0, "salve": 1.0, "resin": 0.3}
	var rule := {"id": "catalyzed", "inputs": {"leaf": 1.0}, "outputs": {"salve": 1.0}, "catalysts": {"resin": 0.1}}
	var unassisted := {"leaf": 8.0}
	expect(Mix.react(unassisted, [rule], 9.0, units).applied.is_empty() and unassisted == {"leaf": 8.0}, "missing catalyst prevents reaction")
	unassisted.resin = 0.099
	expect(Mix.react(unassisted, [rule], 9.0, units).applied.is_empty() and unassisted.resin == 0.099, "subthreshold catalyst remains untouched")
	var assisted := {"leaf": 8.0, "resin": 0.1}
	Mix.react(assisted, [rule], 9.0, units)
	expect(same_parts(assisted, {"salve": 8.0, "resin": 0.1}), "threshold catalyst enables every possible batch without being consumed")
	assisted.leaf = 0.7
	Mix.react(assisted, [rule], 9.0, units)
	expect(same_parts(assisted, {"salve": 8.7, "resin": 0.1}), "same catalyst can assist later additions")
	var invalid := rule.duplicate(true)
	invalid.catalysts = {"leaf": 0.1}
	expect(not Mix.react(assisted, [invalid], 9.0, units).ok, "a rule cannot debit its own declared catalyst")
	var total_a := Mix.total({"x": 1.0e16, "a": 1.0, "b": 1.0})
	var total_b := Mix.total({"b": 1.0, "x": 1.0e16, "a": 1.0})
	expect(total_a == total_b and total_a == 1.0e16 + 2.0, "summation is independent of insertion order and retains accumulated small amounts")
	var fractions := {"leaf": 0.1, "resin": 0.2}
	expect(Mix.react(fractions, [rule], 0.3, units).ok and fractions.has("salve"), "a roundoff at nominal capacity does not reject the reaction")
	expect(not Mix.react(fractions, [rule], 0.299999, units).ok, "genuinely overfull vessel cannot run a reaction")
	var first := {"A": 0.959, "B": 0.003, "C": 0.1}
	var second := {"C": 0.1, "A": 0.959, "B": 0.003}
	var one := {"A": 0.2}
	var two := {"A": 0.2}
	Mix.transfer(first, one, INF, 0.3)
	Mix.transfer(second, two, INF, 0.3)
	expect(one == two and first == second and absf(Mix.total(one) - 0.3) <= 1.0e-16, "fractional pours at a full-capacity boundary are reproducible")
	var trace := ItemInstance.new("wood_bowl", 1, 100.0, {"fuel": 1.0e-8, "gel_paste": 0.0004})
	expect(trace.is_mixed_contents() and trace.get_contents_unit_effects().flammable > 0.0 and trace.get_contents_summary(true).contains("易燃"), "Trace properties survive mixing and appear in the property summary")

func test_gameplay_deposit() -> void:
	var rules := ItemDatabase.get_mixture_rules()
	var initial := rules.duplicate(true)
	rules.clear()
	rules.append({"id": "fixture", "inputs": {"fuel": 1.0}, "outputs": {"potion_jump": 1.0}})
	var bowl := ItemInstance.new("wood_bowl")
	bowl.add_to_container("fuel", 0.75)
	expect(same_parts(bowl.contents, {"potion_jump": 0.75}), "ordinary container deposit runs registered chemistry")
	var source := ItemInstance.new("wood_bowl", 1, 100, {"fuel": 0.25})
	var moved := source.transfer_to(bowl, INF)
	expect(source.contents.is_empty() and same_parts(moved, {"fuel": 0.25}) and same_parts(bowl.contents, {"potion_jump": 1.0}), "transfer subtracts incoming solutes even when the destination reacts")
	rules.append({"id": "bad", "inputs": {}, "outputs": {"fuel": 1}})
	source.contents = {"fuel": 0.5}
	expect(source.transfer_to(bowl, INF).is_empty() and source.contents == {"fuel": 0.5} and bowl.contents == {"potion_jump": 1.0}, "invalid gameplay reaction commits neither vessel")
	rules.assign(initial)

func test_compatibility() -> void:
	var parts := {"A": 1.0, "B": 1.0}
	var base := {"mend": 8.0, "heat": 2.0}
	var rule := {"id": "pair", "requires": {"A": 1.0, "B": 1.0}, "multipliers": {"mend": 1.5, "heat": 0.25}, "add_effects": {"side": 3.0}}
	var effects := Mix.resolve_compatibility(parts, base, [rule])
	expect(same_parts(effects, {"mend": 12.0, "heat": 0.5, "side": 3.0}), "compatibility supports synergy, inhibition and a new side effect")
	expect(parts == {"A": 1.0, "B": 1.0} and base == {"mend": 8.0, "heat": 2.0}, "effect modifiers preserve all ingredients and original effects")
	var half := Mix.resolve_compatibility(Mix.sample(parts, 1.0), {"mend": 4.0, "heat": 1.0}, [rule])
	expect(same_parts(half, {"mend": 6.0, "heat": 0.25, "side": 1.5}), "fractional doses retain concentration and scale side effects")
	expect(Mix.resolve_compatibility({"A": 1.0}, base, [rule]) == base, "missing ingredient cannot trigger a pairing")
