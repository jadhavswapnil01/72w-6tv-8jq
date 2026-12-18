"""Trips v2: a trip as travel legs, stays and visits (plan section 16, feature 1).

The traveller shares tickets, itinerary photos, notes and voice; the server reads them together into one plan with
how each leg is travelled (train, bus, flight, own vehicle, cab...), checks it (gaps, clashes, closures, zones,
night arrivals) and writes short suggestions per item. Every change, by hand, by import or from Saarthi, is shown as
a preview before it is kept. The plan lives in the traveller's encrypted profile next to the stop list that older
features read; that list is drawn from the plan, and changes made to it the old way are taken back into the plan.
"""
