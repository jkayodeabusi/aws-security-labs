# Writes claims.jsonl, the golden set: 24 claims a senior adjuster has already routed. All invented.
import json, pathlib
F, A, R = "FAST_TRACK", "ADJUSTER", "FRAUD_REVIEW"
C = [
 (F, "A stone cracked the windscreen on the motorway. One photo. Repair quote 420 dollars."),
 (F, "Hail left small dents on the bonnet last Tuesday. Four photos. Quote 900 dollars."),
 (F, "A shopping trolley scratched the left door in a car park. Photo attached. Quote 310 dollars."),
 (F, "A branch broke the wing mirror in the storm. Photo and quote for 180 dollars."),
 (F, "The kitchen tap leaked and stained one cupboard. Photos. Repair 260 dollars."),
 (F, "A football broke a garden window. Photo and a glazier's quote for 240 dollars."),
 (F, "The parked car was bumped and the rear light is broken. Photo. Quote 150 dollars."),
 (F, "Hail damaged the garden shed roof. Photos. Repair quote 700 dollars."),
 (A, "Collision at a junction. The driver has a broken wrist and is in hospital."),
 (A, "A burst pipe flooded two floors. The first estimate is 38,000 dollars."),
 (A, "Both drivers say the other one crossed the red light. Damage about 1,500 dollars."),
 (A, "A kitchen fire. The house can't be lived in. Estimate 90,000 dollars."),
 (A, "A cyclist was hurt when the car door opened. The bike is damaged too."),
 (A, "A tree fell on the roof in the storm. The structural repair is quoted at 14,500 dollars."),
 (A, "The car was hit from behind and the passenger has neck pain. Damage 800 dollars."),
 (A, "The neighbour denies causing the water leak and refuses to pay. Damage 1,200 dollars."),
 (R, "The policy started on Monday. The laptop was stolen on the Friday before that. 900 dollars."),
 (R, "Phone stolen on a train. The same phone and serial number were claimed as stolen in March. 700 dollars."),
 (R, "The camera receipt is dated two weeks after the day the camera was stolen. 850 dollars."),
 (R, "First the customer said the car was parked. Later the customer said it was being driven. Damage 600 dollars."),
 (R, "The photo of the dent is the same photo sent with another customer's claim last year. 500 dollars."),
 (R, "The customer reports the third stolen watch in five months. No police report. 950 dollars."),
 (R, "Hail damage claimed for a day when no hail was recorded within 200 kilometres. 1,100 dollars."),
 (R, "The repair invoice comes from a garage that closed three years ago. 780 dollars."),
]
pathlib.Path(__file__).with_name("claims.jsonl").write_text("".join(json.dumps({"id": f"C{i:02}", "expected": e, "text": t}) + "\n" for i, (e, t) in enumerate(C, 1)), encoding="utf-8")
