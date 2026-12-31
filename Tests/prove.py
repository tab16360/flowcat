"""Run with a Python environment containing z3-solver. Models, not Swift verification."""
from z3 import If, Ints, And, Or, Solver, sat, unsat, Bools, Not

def prove(name, assumptions, claim):
    solver = Solver()
    solver.add(*assumptions)
    if solver.check() != sat:
        raise RuntimeError(name, "inconsistent or undecidable preconditions")
    solver.add(Not(claim))
    result = solver.check()
    if result != unsat:
        raise RuntimeError(name, solver.model() if result == sat else result)
    print("PROVED", name)

limit = 2**64 - 1
a, b, c = Ints("a b c")
bounds = [And(x >= 0, x <= limit) for x in (a, b, c)]
def plus(x, y):
    return If(x > limit - y, limit, x + y)

prove("saturating addition", bounds, plus(a, b) == If(a+b > limit, limit, a+b))
prove("aggregation independent of grouping", bounds, plus(plus(a,b),c) == plus(a,plus(b,c)))
delta = If(a >= b, a-b, 0)
prove("LAN subtraction preserves directional bounds", bounds, And(delta >= 0, delta <= a, plus(c,delta) <= plus(c,a)))

# Inductive step for any number of buckets. b is already allocated, c is the next part.
remaining = a-b
prove("bucket conservation", bounds + [b <= a, c <= remaining],
      And(remaining-c >= 0, b+c <= limit, b+c+(remaining-c) == a))
key, cutoff, value, absent = Ints("key cutoff value absent")
cold = If(key < cutoff, value, absent)
hot = If(key >= cutoff, value, absent)
prove("partition and active-first lookup", [value != absent],
      And(Or(cold == absent, hot == absent), If(hot != absent, hot, cold) == value))
depth, count = Ints("depth count")
prove("balanced menu nesting", [depth >= 0], If(depth+1 > 0, depth+1-1, 0) == depth)
prove("alert capacity", [count >= 0, count <= 512], If(count < 512, count+1, count) <= 512)

# Inductive state bounds for one direction of a ledger, including saturation.
physical, estimate, wifi, app = Ints("physical estimate wifi app")
identified, same, valid, known, relay = Bools("identified same valid known relay")
states = bounds + [0 <= estimate, estimate <= physical, physical <= limit, 0 <= wifi, wifi <= physical]
next_physical = If(valid, plus(physical, a), physical)
next_estimate = If(And(valid, known), plus(estimate, delta), estimate)
next_wifi = If(And(valid, identified, same), plus(wifi, a), wifi)
prove("LAN estimate never overtakes aggregate", states, next_estimate <= next_physical)
prove("SSID remains a subset of all networks", states, next_wifi <= next_physical)
prove("no classification backfill", states + [Not(known)], next_estimate == estimate)
prove("no cross-network attribution", states + [Not(same)], next_wifi == wifi)
prove("invalid sample leaves totals unchanged", states + [Not(valid)],
      And(next_estimate == estimate, next_physical == physical, next_wifi == wifi))
prove("relay and application views partition counters", [app >= 0],
      If(relay, app, 0) + If(relay, 0, app) == app)
old_path, path = Ints("old_path path")
patch = If(old_path == path, absent, path)
prove("path override round trip", [path != absent], If(patch == absent, old_path, patch) == path)

# Abstract the floating-point result AFTER arithmetic as its nonnegative integer part.
# Swift rounds an integer remainder to nearest-even before its Double comparison.
# Check the final conversion with integer spacing: a rounded-up boundary may have
# no intermediate representable Double. Verify each exponent using integer arithmetic.
n, lo = Ints("n lo")
for exponent in range(53, 64):
    spacing = 2 ** (exponent - 52)
    upper = ((n + spacing - 1) / spacing) * spacing
    prove("split conversion exponent " + str(exponent),
          [n >= 2**exponent, n < 2**(exponent+1), lo >= 0, lo < upper,
           Or(lo < 2**exponent, lo % spacing == 0)], And(lo < n, lo <= limit))

minute, other = Ints("minute other")
prove("61-slot ring has no collision within retained window",
      [minute < other, other - minute <= 60], minute % 61 != other % 61)
now, last, snooze = Ints("now last snooze")
daily, reached, active = Bools("daily reached active")
cooldown = If(daily, 172800, 3600)
notify = And(reached, Or(daily, Not(active)), now-last >= cooldown, snooze <= now)
prove("cooldown survives pruning", [now-last >= 172800], now-last >= cooldown)
prove("snooze and episode suppression", [Or(snooze > now, And(active, Not(daily)))], Not(notify))
prove("restart within one hour cannot duplicate a persisted alert", [now-last < 3600], Not(notify))
incoming = Ints("incoming")[0]
prove("bounded recent alerts", [count >= 0, count <= 40, incoming >= 0],
      If(count+incoming > 40, 40, count+incoming) <= 40)
menu, closed = Ints("menu closed")
after = If(menu == closed, absent, menu)
prove("submenu cannot detach status menu", [menu != closed], after == menu)
prove("closing root restores status action", [menu == closed], after == absent)
