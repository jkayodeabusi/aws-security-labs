"""Writes cost/policy.txt: a made-up home policy, long enough to show what sending all of it costs."""
from pathlib import Path
T = {"Hail": "dents, cracks and holes in the roof, gutters and siding", "Storm": "damage by wind above 90 km/h, and by objects that the wind carries", "Water": "sudden leaks from pipes, tanks and machines inside the home",
     "Flood": "water that enters from outside, only if the flood option is on your policy page", "Fire": "fire, smoke and the water used to put a fire out", "Theft": "things stolen after someone forced a door, a window or a lock",
     "Glass": "broken windows, mirrors and glass doors", "Power": "machines damaged by a power surge", "Frost": "pipes that freeze while the home is heated to at least 12 degrees", "Trees": "fallen trees, and the cost of taking them away",
     "Garden": "sheds, fences and garden furniture", "Bicycles": "bicycles stolen from a locked room or shed", "Jewellery": "jewellery at home, and up to 30 days away from home", "Phones": "phones and laptops that fall or get wet",
     "Guests": "things that belong to guests who stay overnight", "Hotel": "a hotel while your home can't be lived in", "Liability": "damage that you cause to other people by accident", "Pets": "damage that your dog or cat causes to other people",
     "Moving": "your things during a move, for 60 days", "Renovation": "building work, if you told us before it started"}
out = ["HALCYON MUTUAL · HOME POLICY (made up for this lab)"]
for i, (k, v) in enumerate(T.items(), 1):
    d, m = 250 + 50 * (i % 6), 2000 * (1 + i % 9)
    out += [f"\n## {i}. {k}", f"{i}.1 We cover {v}.", f"{i}.2 You pay the first ${d}. We pay at most ${m:,} for each event, and ${m * 3:,} in a year.",
            f"{i}.3 Tell us within {7 + i % 5 * 7} days. Send photos, the date and the time, and a quote from a repair company if the damage is above ${d * 4:,}.",
            f"{i}.4 We don't cover wear, damage that was there before the policy started, or damage that somebody in your home caused on purpose.",
            f"{i}.5 If you repair {k.lower()} damage before we agreed, keep the broken parts and the receipts for 90 days. We may ask an adjuster to visit."]
Path(__file__).with_name("policy.txt").write_text("\n".join(out), encoding="utf-8")
