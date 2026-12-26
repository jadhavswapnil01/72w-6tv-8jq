"""What every traveller in India may need to know wherever they are, and no town's guide says: a bite, a bad stomach, a lost passport, the
waiting list, what is forbidden. A phone without internet finds these the way it finds the words of a guide (vectors.py), so nobody has to
rely on what a small model remembers: asked without notes, models up to 1.4 GB called tap water safe and a drink in Gujarat legal.

Kept by hand, one statement each, from the pages named beside them (read on 26 December 2026). Whoever changes a line raises [EDITION]:
the file is made again and phones fetch it.
"""
from __future__ import annotations

EDITION = 2

NCDC = ("Health Ministry, snake bite guidelines", "https://ncdc.mohfw.gov.in/uploads/pdf/Standard-Treatment-Guidelines-for-Management-of-Snake-Bite.pdf")
WHO = ("WHO, rabies", "https://www.who.int/news-room/fact-sheets/detail/rabies")
WATER = ("CDC, food and water", "https://wwwnc.cdc.gov/travel/page/food-water-safety")
STOMACH = ("CDC, travellers' diarrhoea", "https://wwwnc.cdc.gov/travel/page/travelers-diarrhea")
MOTION = ("CDC, motion sickness", "https://wwwnc.cdc.gov/travel/page/motion-sickness")
HEIGHT = ("CDC, high altitudes", "https://wwwnc.cdc.gov/travel/page/travel-to-high-altitudes")
HEAT = ("CDC, heat", "https://wwwnc.cdc.gov/travel/page/heat-illnesses")
INDIA = ("CDC, India", "https://wwwnc.cdc.gov/travel/destinations/traveler/none/india")
BURNS = ("WHO, burns", "https://www.who.int/news-room/fact-sheets/detail/burns")
UK = ("UK travel advice, India", "https://www.gov.uk/foreign-travel-advice/india/safety-and-security")
NUMBERS = ("Incredible India, emergency", "https://incredibleindia.gov.in/en/emergency")
WOMEN = ("National Commission for Women", "https://www.ncw.gov.in/other-useful-helplines/")
DENGUE = ("CDC, dengue", "https://www.cdc.gov/dengue/treatment/index.html")
RAIL = ("Indian Railways", "https://www.irctc.co.in")
REFUNDS = ("Time Out India, the railway's rules from April 2026",
           "https://www.timeout.com/india/news/indian-railways-new-rules-explained-cancellations-tatkal-bookings-and-more-032526")
TATKAL = ("EaseMyTrip, Tatkal", "https://www.easemytrip.com/blog/tatkal-ticket-booking-guide")
OWN = ("", "")                         # common knowledge, looked over but with no page to name

# part of the guide (the icon and the group), what it is about, what it says, where it stands
STATEMENTS: list[tuple[str, str, str, tuple[str, str]]] = [
    # ---- when something is wrong
    ("safety", "Emergency number", "The emergency number everywhere in India is 112, for police, ambulance and fire; it is free and answers in English and Hindi", NUMBERS),
    ("safety", "Emergency numbers", "Direct numbers in India: police 100, fire 101, ambulance 102 or 108", NUMBERS),
    ("safety", "Tourist helpline", "The tourist helpline of India is 1363 or 1800 11 1363, day and night, in English, Hindi and other languages", NUMBERS),
    ("safety", "Women's helplines", "Helplines for women in trouble in India: 181, 1091 and 14490; in danger call 112", WOMEN),
    ("safety", "Children", "The child helpline of India is 1098, day and night, for a child that is lost or in trouble", WOMEN),
    ("safety", "Online fraud", "If money was taken from your account, by a scam call, a fake link or UPI, call the cyber crime helpline 1930 at once and tell your bank", WOMEN),
    ("safety", "Lost passport", "If your passport is lost or stolen, go to the police first: you need their report for a new passport and for the exit visa; then call your embassy", UK),
    ("safety", "Lost phone", "A lost or stolen phone can be blocked at sancharsaathi.gov.in with the police report; block the SIM and UPI with your operator and bank as well",
     ("Sanchar Saathi", "https://www.sancharsaathi.gov.in")),
    ("safety", "Lost wallet", "Wallet or purse lost or stolen: block the cards at once in your bank's app or by its helpline, then report it at any police station; UPI on your phone goes on working", OWN),
    ("safety", "Theft", "Something was stolen: any police station in India has to take your complaint, wherever it happened (Zero FIR); ask for a copy, insurers want it", OWN),
    ("safety", "Accident", "After a road accident call 112, do not move somebody badly hurt unless they are in danger, and stay until the police say you may go", UK),
    ("safety", "Being followed", "Somebody follows or bothers you: go where people are, into a shop, a hotel or a police station, call somebody and stay on the phone; in danger "
     "call 112 or use SOS in this app", OWN),
    # ---- health
    ("health", "Snake bite", "Snake bite: go to the nearest hospital at once or call 112 or 108; only a hospital has the antivenom", NCDC),
    ("health", "Snake bite", "After a snake bite keep the person calm and the bitten limb still, splinted like a broken one, rings and shoes off; they must not walk or drive", NCDC),
    ("health", "Snake bite", "Snake bite, never do: no tight band or tourniquet, no cutting or sucking, no herbs, nothing to eat or drink, and do not try to catch the snake", NCDC),
    ("health", "Dog or monkey bite", "Bitten or scratched by a dog, monkey, cat or bat: wash the wound with soap and running water for 15 minutes, then go to a hospital the same day "
     "for the rabies vaccine", WHO),
    ("health", "Rabies", "Rabies always kills once it shows, and the vaccine in time prevents it: do not wait to see whether the dog is ill, even after a small scratch", WHO),
    ("health", "Tap water", "Do not drink tap water in India: drink sealed bottled, boiled or properly filtered water, and brush your teeth with it too", WATER),
    ("health", "Ice", "Ice is often made of tap water: leave it out of juice, lassi and cold drinks unless you trust the place", WATER),
    ("health", "Food safety", "Eat what is freshly cooked and still steaming hot; careful with cut fruit, raw salad, chutneys and food that stood on a buffet", WATER),
    ("health", "Street food", "Street food is safest where it is cooked in front of you, steaming hot, and many people eat; leave out raw toppings and water", WATER),
    ("health", "Upset stomach", "Diarrhoea or food poisoning: drink a lot, best oral rehydration salts (ORS) from any pharmacy, and eat lightly; see a doctor for blood, "
     "high fever, or when nothing stays down", STOMACH),
    ("health", "Motion sickness", "Feeling sick or vomiting in a bus or car on a winding ghat road: sit in front, look far ahead at the horizon, fresh air, eat little; ginger or "
     "sour sweets help some", MOTION),
    ("health", "Motion sickness tablets", "Tablets against motion sickness are taken before the ride and make many sleepy: ask a pharmacist, and never take them before driving", MOTION),
    ("health", "Altitude sickness", "Headache, nausea, tiredness and no appetite high in the mountains are altitude sickness; it starts from about 2,400 m: rest, drink, and do not go "
     "higher until it is gone", HEIGHT),
    ("health", "Altitude sickness, danger", "Confusion, stumbling, or breathlessness at rest high up is deadly altitude sickness: go down at once and call 112", HEIGHT),
    ("health", "Going up slowly", "Above 2,750 m sleep no more than about 500 m higher each day, with a day of rest every 1,000 m; no alcohol for the first two days", HEIGHT),
    ("health", "Heat exhaustion", "Dizzy, sweating, headache and sick in the heat: go into the shade, cool down with water and a fan, and sip water or ORS", HEAT),
    ("health", "Heat stroke", "Somebody hot who stops sweating, is confused or faints has heat stroke: call 112 or 108 and cool them with water meanwhile", HEAT),
    ("health", "Mosquitoes", "Mosquitoes carry dengue and malaria in India, dengue by day too: use a repellent with DEET or picaridin, long sleeves, and a net or closed windows", INDIA),
    ("health", "Fever", "Fever during or after a trip in India can be dengue or malaria: have a blood test the same day, take paracetamol, not aspirin or ibuprofen", DENGUE),
    ("health", "Dengue, danger", "Belly pain, vomiting again and again, or bleeding from nose or gums a day or two after the fever has gone is severe dengue: go to a hospital at once", DENGUE),
    ("health", "Chest pain", "Chest pain, trouble breathing, a face or arm that goes weak, or somebody who does not wake up: call 112 or 108 now", OWN),
    ("health", "Pharmacy", "Pharmacies are called medical or chemist and open late in most towns; bring the name of the medicine, and a prescription for antibiotics and strong ones", OWN),
    ("health", "Before the trip", "Doctors advise a check of vaccines a month or more before a trip to India: hepatitis A and typhoid for most, others by region", INDIA),
    ("health", "Air pollution", "The air in Delhi and the cities of the north is worst from October to February: people with asthma or heart trouble should plan for a mask and short stays", UK),
    ("health", "Swimming", "Rivers and many beaches in India have strong currents and no lifeguards: ask locals first, and never swim after alcohol or where a sign forbids it", UK),
    ("health", "Burns", "Burnt or scalded: cool it under running water for about 20 minutes, take off rings and tight things early, then cover it with a clean cloth", BURNS),
    ("health", "Burns", "On a burn put no ice, oil, butter, toothpaste or paste, and do not break blisters; a deep or large burn, one from electricity or chemicals, or on face, "
     "hands or feet belongs in a hospital", BURNS),
    ("health", "Drowning", "Somebody is in trouble in the water: call 112, shout for help, and reach out a stick or throw something that floats; do not jump in after them", OWN),
    # ---- the law
    ("rules", "Alcohol", "Alcohol is banned in Gujarat, Bihar, Nagaland, Mizoram and Lakshadweep, also for visitors: do not carry or drink it there; Gujarat gives visitors a permit on request", UK),
    ("rules", "Drinking age", "The legal age for alcohol depends on the state, from 18 to 25; drinking in public places such as parks and streets is illegal",
     ("Wikipedia, alcohol laws of India", "https://en.wikipedia.org/wiki/Alcohol_laws_of_India")),
    ("rules", "Dry days", "No alcohol is sold on dry days: 26 January, 15 August, 2 October, around elections, and on festivals that differ by state", UK),
    ("rules", "Vapes", "E-cigarettes and vapes are banned in India: they cannot be bought, and are taken away at airports", UK),
    ("rules", "Smoking", "Smoking is forbidden in public places, stations, trains and buses in India; only in marked smoking areas", UK),
    ("rules", "Drugs", "Drugs, cannabis included, are illegal in India: even a small amount can bring months in prison", UK),
    ("rules", "Drones", "Drones over 250 g must be registered on Digital Sky, and flying near airports, borders, monuments and in many parks is forbidden",
     ("Digital Sky", "https://digitalsky.dgca.gov.in")),
    ("rules", "Satellite phones", "Satellite phones, satellite messengers and handheld GPS devices are illegal in India without a licence, even in your bag at the airport", UK),
    ("rules", "Photography", "Do not photograph airports, military places, bridges at the border or security staff; inside many temples photos are forbidden: look for the sign or ask", UK),
    ("rules", "Permits", "Arunachal Pradesh, Nagaland, Mizoram and Manipur need an Inner Line Permit, also for Indians from other states; Lakshadweep needs an entry permit", OWN),
    ("rules", "Driving licence", "To drive or ride in India a visitor needs the licence of home and an international driving permit; Indians carry theirs, on paper or in DigiLocker", UK),
    ("rules", "Helmet", "Rider and passenger both need a helmet on a motorbike or scooter, and everybody in a car a seat belt; India drives on the left", OWN),
    ("rules", "Renting a scooter", "A scooter or bike for hire has a black number plate with yellow letters; take photos of scratches first and ask for the insurance paper", OWN),
    ("rules", "Wildlife", "Buying ivory, corals, skins or feathers of wild animals is a crime in India; do not feed monkeys, and keep food and bags closed near them", UK),
    ("rules", "Hotel and ID", "Every guest shows a photo ID at a hotel in India; foreigners show passport and visa, and the hotel reports them (Form C)", OWN),
    ("rules", "Couples in hotels", "No law in India forbids two adults who are not married to share a hotel room, but some hotels refuse it: ask before booking", OWN),
    # ---- trains
    ("getting_around", "Waiting list", "With a waiting list ticket you may not travel in sleeper or AC coaches; an online ticket still waiting after the chart is cancelled and refunded by itself", RAIL),
    ("getting_around", "RAC", "RAC means you may board and get a seat to share; a full berth follows when somebody does not come", RAIL),
    ("getting_around", "PNR status", "Whether a train ticket is confirmed shows with the PNR in the IRCTC or RailOne app, or by calling 139; the chart is made some hours before departure", RAIL),
    ("getting_around", "Tatkal tickets", "Tatkal train tickets open one day before the journey: 10 am for AC classes, 11 am for sleeper and second seating; online only with an Aadhaar-verified account", TATKAL),
    ("getting_around", "Booking ahead", "Reserved train tickets open 60 days before the journey; popular trains fill within days", RAIL),
    ("getting_around", "Cancelling a train ticket", "Cancelling a confirmed train ticket costs a small fee until 72 hours before, 25% until 24 hours, 50% until 8 hours, and after that all of it", REFUNDS),
    ("getting_around", "Late train", "If a train is more than three hours late and you do not travel, the full fare is refunded", RAIL),
    ("getting_around", "Changing the boarding station", "The boarding station of a reserved train ticket can be changed online until shortly before departure", REFUNDS),
    ("getting_around", "Missed train", "Missed a train: nothing comes back for a confirmed ticket, and it is not valid on another reserved train; buy an unreserved ticket for the next one at the counter, or take a bus", REFUNDS),
    ("getting_around", "Railway helpline", "On a train or station call 139 for help, safety, a complaint, or something left behind", RAIL),
    ("getting_around", "ID on the train", "On a train one of the travellers on the ticket must show an original photo ID, or one in DigiLocker", RAIL),
    ("getting_around", "Sleeping on the train", "On trains the middle berth may be opened from 10 pm to 6 am; in those hours others must let you sleep", RAIL),
    ("getting_around", "Luggage on the train", "Free luggage on trains: 70 kg in first AC, 50 kg in AC 2-tier, 40 kg in AC 3-tier and sleeper, 35 kg in second class", RAIL),
    ("getting_around", "Valuables on the train", "On night trains chain your bag under the berth, keep phone and money on you, and take no food or drink from strangers", UK),
    # ---- getting around
    ("getting_around", "Auto fares", "Before an auto ride ask for the meter or agree on the price; ride apps such as Uber, Ola and Rapido show the usual fare", UK),
    ("getting_around", "Taxis at night", "At night take an app or prepaid taxi rather than one from the street, sit behind, and share the ride with somebody", UK),
    ("getting_around", "Fake guides and touts", "Your hotel is closed, the train is cancelled, the ticket office moved: touts say this at stations; check for yourself at the counter or in the app", UK),
    ("getting_around", "Power banks on flights", "Power banks and spare batteries go into the cabin bag, never into checked luggage; lighters and vapes are not allowed at all", OWN),
    ("getting_around", "Driving at night", "Avoid long drives after dark in India: unlit vehicles, animals and fog; on ghat roads the vehicle going uphill has the right of way", OWN),
    ("getting_around", "Monsoon", "From June to September heavy rain can block hill roads with landslides and stop trains: keep a spare day and ask before setting out", OWN),
    # ---- money
    ("money", "Cash and cards", "Carry some cash in small notes: villages, autos, temples and small shops may take nothing else; elsewhere UPI works nearly everywhere", OWN),
    ("money", "UPI for visitors", "Visitors from abroad can pay by UPI with a prepaid UPI One World wallet, made at airports and money changers with passport and visa",
     ("NPCI UPI One World", "https://www.npci.org.in/what-we-do/upi/upi-one-world")),
    ("money", "Tipping", "Tips are welcome in India, never a must: about 10% in a restaurant when no service charge is on the bill, some small notes for a driver or porter", OWN),
    ("money", "Service charge", "A service charge on a restaurant bill is voluntary in India: you may ask to have it taken off", OWN),
    ("money", "Bargaining", "Bargaining is normal at markets, stalls and with autos: offer about half and meet in between; shops with price labels have fixed prices", OWN),
    ("money", "Printed price", "Packed goods in India carry the highest price allowed (MRP): nobody may ask more for a bottle of water or a snack", OWN),
    ("money", "Foreign money", "Travellers declare more than 5,000 US dollars in notes when they arrive in India; change money at banks and licensed changers and keep the receipt", UK),
    ("money", "Entry for children", "Children under 15 enter the monuments of the Archaeological Survey of India free", OWN),
    # ---- manners and everyday things
    ("etiquette", "Temples", "At temples, mosques and gurdwaras take off your shoes, cover shoulders and knees, and in gurdwaras and mosques your head as well", UK),
    ("etiquette", "Left hand", "Give, take and eat with the right hand; the left one counts as unclean", OWN),
    ("etiquette", "Greeting", "Namaste with folded hands is a greeting for everybody; shake hands with a woman only when she offers hers", OWN),
    ("etiquette", "Affection in public", "Holding hands is fine in most places; kissing in public offends many people and can bring trouble with the police", UK),
    ("etiquette", "Photos of people", "Ask people before you take their photo, women and holy men above all", OWN),
    ("practical", "Sockets", "India has 230 volts and sockets of type C, D and M; plugs with two round pins fit nearly everywhere", OWN),
    ("practical", "Time", "All of India has one time, five and a half hours ahead of UTC, and no summer time", OWN),
    ("practical", "SIM card", "For a SIM card bring a photo ID, visitors the passport and visa; official shops of Airtel, Jio and Vi activate it within hours", OWN),
    ("practical", "No signal", "Without a signal: maps, the guide, your trip and the SOS page of this app keep working; send a text before you go where there is no network", OWN),
    ("practical", "Toilets", "Clean toilets are found at fuel stations, malls, larger restaurants, museums and Sulabh complexes; carry paper and a sanitizer", OWN),
    ("practical", "Packing for the hills", "For the hills pack layers, a warm jacket, a rain cover, shoes with grip, sunscreen, a torch and your medicines, also in summer", OWN),
    ("practical", "Packing for the plains", "For the hot plains pack loose cotton, a hat, sunglasses, sunscreen, a water bottle and ORS", OWN),
    ("practical", "Trekking", "Trek in a group or with a local guide, tell your stay the way and when you are back, start early, and turn round when the weather does", UK),
    ("practical", "Women travelling alone", "Travelling alone as a woman: arrive by daylight, take app taxis, choose stays with good reviews by women, and share where you are with somebody", UK),
    # ---- what the phone cannot know by itself
    ("online", "Scores and news", "Match results, scores, today's news and who won change by the hour: I can look them up when you have internet", OWN),
    ("online", "Weather ahead", "Whether it rains or how warm it will be tomorrow needs the forecast: I can look it up when you have internet", OWN),
    ("online", "Train times and numbers", "Train numbers, times, delays and free seats change: I can look them up when you have internet, or call 139", OWN),
    ("online", "Prices and rates", "Today's fuel price, gold price, exchange rate, flight or hotel prices need the internet", OWN),
]


# How people ask for it, by what it is about. A statement is found by its own words and by these, filed as questions: "loose motions" is in
# no guideline. Of 63 questions the statement alone answered 56 first and 8 beyond doubt, with these all
# and 58; of 43 written afterwards 40 and 28, and none was sure of something wrong.
ASKED: dict[str, tuple[str, ...]] = {
    "Emergency number": ("what number do I call in an emergency", "which number do I call for help", "emergency mein kaunsa number lagaye", "इमरजेंसी नंबर क्या है"),
    "Emergency numbers": ("police number", "ambulance number", "fire brigade number", "there is a fire in the hotel", "aag lag gayi", "police ka number kya hai", "एम्बुलेंस का नंबर"),
    "Tourist helpline": ("tourist helpline number", "who helps tourists in India"),
    "Women's helplines": ("women helpline number", "mahila helpline number", "महिला हेल्पलाइन"),
    "Children": ("child helpline number", "I found a lost child"),
    "Online fraud": ("I was cheated online", "money deducted by a scam call", "UPI fraud kaha complaint kare", "ऑनलाइन धोखा हो गया"),
    "Lost passport": ("I lost my passport", "passport kho gaya", "my passport was stolen"),
    "Lost phone": ("my phone was stolen", "I lost my phone", "phone kho gaya kya karu", "फ़ोन चोरी हो गया"),
    "Lost wallet": ("my wallet was stolen", "I lost my purse", "wallet chori ho gaya kya karu", "my cards were stolen", "पर्स चोरी हो गया"),
    "Theft": ("my bag was stolen", "saman chori ho gaya", "how do I file a police complaint", "FIR kaise kare", "I was robbed"),
    "Being followed": ("a man is following me", "somebody is harassing me", "I feel unsafe here", "koi mera peecha kar raha hai", "ladka pareshan kar raha hai", "कोई मेरा पीछा कर रहा है"),
    "Accident": ("we had a road accident", "accident ho gaya kya kare", "a car hit us", "we fell off the scooter"),
    "Snake bite": ("snake bite first aid", "a snake has bitten me", "saanp ne kaata", "साँप ने काट लिया"),
    "Dog or monkey bite": ("a dog has bitten me", "a monkey bit me", "bandar ne kaat liya", "a cat scratched me", "कुत्ते ने काटा"),
    "Rabies": ("do I need a rabies injection", "rabies vaccine after a dog bite"),
    "Tap water": ("can I drink the tap water", "is the water safe to drink", "nal ka paani pee sakte hai", "नल का पानी पी सकते हैं"),
    "Ice": ("is ice in drinks safe", "can I drink juice with ice"),
    "Food safety": ("how do I avoid getting sick from food", "which food is not safe"),
    "Street food": ("is street food safe", "street food khana safe hai kya", "रास्ते का खाना सुरक्षित है"),
    "Upset stomach": ("I have diarrhoea", "loose motions", "dast lag gaye", "how do I make ORS", "food poisoning what to do", "stomach pain after eating", "pet kharab ho gaya", "पेट ख़राब है"),
    "Motion sickness": ("I feel like vomiting in the bus", "car sick on winding roads", "gaadi mein ulti aati hai", "बस में उल्टी आ रही है"),
    "Motion sickness tablets": ("tablet for vomiting in the bus", "medicine for motion sickness"),
    "Altitude sickness": ("headache in the mountains", "I feel sick at high altitude", "oonchai par sar dard", "ऊँचाई पर सिर दर्द"),
    "Altitude sickness, danger": ("short of breath at high altitude", "confused at high altitude", "pahad par saans phool rahi hai"),
    "Going up slowly": ("how do I get used to the altitude", "how to avoid altitude sickness", "how fast can I go up to a high place", "how many days to acclimatise in Leh"),
    "Heat exhaustion": ("I feel dizzy from the heat", "garmi se chakkar aa raha hai", "dehydration"),
    "Heat stroke": ("somebody fainted in the heat", "loo lag gayi", "heat stroke what to do"),
    "Mosquitoes": ("how to protect against mosquitoes", "is there malaria or dengue", "machhar se kaise bache"),
    "Fever": ("I have a fever", "bukhar hai kya kare", "बुख़ार आ रहा है"),
    "Dengue, danger": ("dengue warning signs",),
    "Chest pain": ("chest pain", "heart attack", "he cannot breathe", "seene mein dard", "somebody is unconscious", "pain in the left arm and sweating"),
    "Burns": ("I burnt my hand", "hot water fell on me", "haath jal gaya kya lagaye", "हाथ जल गया"),
    "Drowning": ("somebody is drowning", "koi doob raha hai", "he fell into the river"),
    "Pharmacy": ("do I need a prescription", "where do I buy medicine"),
    "Before the trip": ("which vaccines do I need for India",),
    "Air pollution": ("how bad is the air pollution", "do I need a mask in Delhi"),
    "Swimming": ("is it safe to swim here", "can I swim in the river", "can I swim in the sea"),
    "Alcohol": ("is alcohol allowed in Gujarat", "dry states of India", "Bihar mein sharab mil sakti hai", "can I carry alcohol to another state"),
    "Drinking age": ("what is the drinking age", "can I drink beer in public"),
    "Dry days": ("is today a dry day", "why are the liquor shops closed"),
    "Vapes": ("can I bring my vape", "are e-cigarettes allowed"),
    "Smoking": ("where can I smoke", "is smoking allowed"),
    "Drugs": ("is weed legal", "ganja legal hai kya", "is cannabis allowed", "bhang legal hai kya"),
    "Drones": ("can I fly a drone", "drone uda sakte hai kya", "do I need a permit for a drone"),
    "Satellite phones": ("can I bring a satellite phone", "is Garmin inReach allowed"),
    "Photography": ("where is taking photos forbidden", "photo lena mana hai kya"),
    "Permits": ("do I need an inner line permit", "which states need a permit"),
    "Driving licence": ("can I drive with my foreign licence", "do I need an international driving permit"),
    "Helmet": ("is a helmet compulsory", "which side of the road do they drive on"),
    "Renting a scooter": ("what do I check when I rent a scooter", "how do I rent a bike"),
    "Wildlife": ("can I feed the monkeys", "bandar pareshan kar rahe hai"),
    "Hotel and ID": ("why does the hotel want my passport", "which ID do I need for the hotel", "hotel mein kaunsa id lagta hai"),
    "Couples in hotels": ("can unmarried couples stay in a hotel", "unmarried couple hotel allowed hai kya"),
    "Waiting list": ("can I travel with a waiting list ticket", "waiting ticket se travel kar sakte hai kya", "my train ticket is not confirmed", "my ticket is WL 14 can I board", "ticket confirm nahi hua", "वेटिंग टिकट"),
    "RAC": ("what does RAC mean", "RAC ticket ka matlab"),
    "PNR status": ("is my train ticket confirmed", "how do I check the PNR status", "when is the chart prepared"),
    "Tatkal tickets": ("tatkal booking time", "tatkal kab khulta hai", "how do I book a train ticket for tomorrow"),
    "Booking ahead": ("how early can I book a train ticket", "when does train booking open"),
    "Cancelling a train ticket": ("how much money do I get back for a train ticket", "train ticket cancel karne par kitna refund", "cancellation charges of a train ticket",
                                  "refund when I cancel some hours before departure"),
    "Late train": ("my train is late can I get a refund", "train late hai refund milega"),
    "Changing the boarding station": ("can I board from another station", "boarding station kaise badle"),
    "Missed train": ("I missed my train", "train chhoot gayi"),
    "Railway helpline": ("railway helpline number", "I forgot my bag in the train", "train mein saman chhoot gaya", "complaint about the train"),
    "ID on the train": ("do I need an ID on the train", "is a photo of Aadhaar enough on the train"),
    "Sleeping on the train": ("when can I open the middle berth", "people sit on my berth at night"),
    "Luggage on the train": ("how much luggage can I take on the train", "how many kg are allowed in sleeper class", "train mein kitna saman le ja sakte hai"),
    "Valuables on the train": ("is it safe to sleep on the train", "how do I keep my luggage safe on the train"),
    "Auto fares": ("the auto driver asks too much", "how much should an auto cost", "auto wala zyada paise maang raha hai", "Uber or Ola"),
    "Taxis at night": ("is a taxi safe at night", "raat ko cab safe hai kya"),
    "Fake guides and touts": ("he says my hotel is closed", "common tourist scams", "is this a scam"),
    "Power banks on flights": ("is a power bank allowed on a flight", "what is not allowed in the cabin bag"),
    "Driving at night": ("is it safe to drive at night", "are the roads safe after dark"),
    "Monsoon": ("travelling in the monsoon", "are the roads open in the rain"),
    "Cash and cards": ("do I need cash", "can I pay by card", "cash rakhna zaroori hai kya"),
    "UPI for visitors": ("can foreigners use UPI", "how do I pay with Google Pay as a foreigner"),
    "Tipping": ("how much do I tip", "is tipping expected", "tip kitna dena chahiye", "टिप कितनी देनी चाहिए"),
    "Service charge": ("do I have to pay the service charge",),
    "Bargaining": ("how do I bargain", "can I negotiate the price"),
    "Printed price": ("the shop charges more than MRP", "dukandar MRP se zyada le raha hai", "what is MRP", "a water bottle is sold for more than the printed price"),
    "Foreign money": ("where do I change money", "how much cash can I bring to India"),
    "Entry for children": ("do children pay entry at monuments",),
    "Temples": ("what do I wear in a temple", "do I take off my shoes at the temple", "can I go into a mosque", "mandir mein kya pehne"),
    "Left hand": ("can I eat with my left hand",),
    "Greeting": ("how do I greet people in India", "what does namaste mean", "how do I say hello"),
    "Affection in public": ("can we kiss in public", "can couples hold hands"),
    "Photos of people": ("may I take photos of people",),
    "Sockets": ("which plug adapter do I need", "what voltage does India have"),
    "Time": ("which time zone is India", "time difference to India"),
    "SIM card": ("how do I get a SIM card", "tourist SIM", "which SIM is best"),
    "No signal": ("what works without internet", "there is no network here"),
    "Toilets": ("where do I find a clean toilet", "toilets on the highway"),
    "Packing for the hills": ("what do I pack for the mountains", "pahad ke liye kya pack kare", "what clothes for a hill station"),
    "Packing for the plains": ("what do I pack for hot weather",),
    "Trekking": ("trekking safety tips", "can I trek alone"),
    "Women travelling alone": ("is India safe for solo women", "tips for women travelling alone", "akeli ladki ke liye safe hai kya", "I travel alone what should I look out for",
                              "main akeli travel kar rahi hu", "मैं अकेली सफ़र कर रही हूँ"),
    "Scores and news": ("who won the match", "today's news", "aaj ka match kaun jeeta", "live cricket score"),
    "Weather ahead": ("will it rain", "weather tomorrow", "kal mausam kaisa rahega", "कल बारिश होगी क्या"),
    "Train times and numbers": ("which train goes there", "what time does the bus leave", "last bus timing", "bus kab hai", "train number", "is my train on time", "train kitne baje hai", "are there seats on the train"),
    "Prices and rates": ("petrol price today", "gold rate today", "dollar to rupee", "how much is the flight"),
}


def pack() -> dict:
    """As vectors.made reads it, in the place of a guide."""
    return {"version": EDITION, "city": {"id": 0, "name": "India", "aliases": []}, "basics": STATEMENTS, "asked": ASKED}
