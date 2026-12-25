// lib/features/flex/small_words.dart
//
// Written by training/eyes_teach.py write. Plain words for every kind of photo, as the small model spells them; how well they tell
// the kinds apart was measured on free photos (docs, design 23.6). The phone turns them into numbers itself.
import 'photo_facts.dart';

const smallMark = '6950d8a3';

/// How much a little closer means, and a small start for each kind.
const smallSteep = 77.6;
const smallStarts = <Kind, double>{
  Kind.view: 0.40,
  Kind.water: 0.76,
  Kind.waterfall: 0.47,
  Kind.sunset: 1.59,
  Kind.monument: -0.08,
  Kind.temple: -1.60,
  Kind.street: 0.52,
  Kind.market: -0.62,
  Kind.flower: 1.23,
  Kind.food: -0.39,
  Kind.drink: -0.52,
  Kind.people: -0.64,
  Kind.crowd: -1.10,
  Kind.train: -0.13,
  Kind.road: -0.45,
  Kind.boat: -0.21,
  Kind.animal: -0.34,
  Kind.room: 0.38,
  Kind.night: 0.30,
  Kind.paper: -0.11,
  Kind.sign: 0.29,
  Kind.screen: 0.28,
  Kind.craft: -0.02,
};

const smallWords = <Kind, List<List<int>>>{
  Kind.view: [
    [49406, 320, 1125, 539, 5873, 49407], // a photo of mountains
    [49406, 320, 3184, 1093, 962, 5289, 537, 28649, 49407], // a wide view over hills and valleys
    [49406, 320, 5727, 593, 1901, 6494, 49407], // a landscape with green fields
    [49406, 320, 3274, 20014, 49407], // a tea plantation
    [49406, 14191, 3965, 14067, 49407], // snowy mountain peaks
    [49406, 320, 3136, 530, 518, 32872, 49407], // a valley in the Himalayas
    [49406, 320, 1093, 633, 320, 2682, 49407], // a view from a hill
    [49406, 320, 5727, 49407], // a landscape
    [49406, 1901, 5289, 530, 518, 11946, 49407], // green hills in the mist
    [49406, 320, 4167, 633, 4348, 49407], // a forest from above
    [49406, 320, 3965, 3511, 49407], // a mountain pass
    [49406, 25293, 4921, 530, 518, 5873, 49407], // trekking trail in the mountains
    [49406, 4741, 6494, 593, 8612, 4682, 49407], // rice fields with palm trees
    [49406, 320, 7301, 593, 5094, 23526, 49407], // a desert with sand dunes
    [49406, 9648, 5289, 1798, 320, 1746, 2390, 49407], // rocky hills under a blue sky
  ],
  Kind.water: [
    [49406, 320, 1125, 539, 320, 2553, 49407], // a photo of a lake
    [49406, 320, 2117, 537, 518, 2102, 49407], // a beach and the sea
    [49406, 320, 2473, 5727, 49407], // a river landscape
    [49406, 320, 7011, 1663, 1573, 593, 8612, 4682, 49407], // a calm backwater with palm trees
    [49406, 320, 2553, 1957, 5873, 49407], // a lake between mountains
    [49406, 7882, 525, 320, 10355, 2117, 49407], // waves on a sandy beach
    [49406, 320, 3720, 593, 6135, 49407], // a coast with rocks
    [49406, 518, 2102, 5928, 49407], // the sea shore
    [49406, 320, 2473, 530, 320, 3136, 49407], // a river in a valley
    [49406, 320, 8686, 2117, 593, 8612, 4682, 49407], // a tropical beach with palm trees
    [49406, 320, 1746, 2553, 49407], // a blue lake
    [49406, 518, 4918, 49407], // the ocean
  ],
  Kind.waterfall: [
    [49406, 320, 1125, 539, 320, 16403, 49407], // a photo of a waterfall
    [49406, 1573, 7293, 962, 6135, 49407], // water falling over rocks
    [49406, 320, 16403, 530, 518, 4167, 49407], // a waterfall in the forest
    [49406, 320, 3638, 16403, 530, 518, 18872, 49407], // a large waterfall in the monsoon
    [49406, 320, 29065, 49407], // a cascade
  ],
  Kind.sunset: [
    [49406, 320, 1125, 539, 320, 3424, 49407], // a photo of a sunset
    [49406, 320, 5610, 593, 550, 4287, 2390, 49407], // a sunrise with an orange sky
    [49406, 518, 2176, 5264, 962, 518, 2102, 49407], // the sun setting over the sea
    [49406, 320, 26149, 530, 2184, 539, 550, 4287, 2390, 49407], // a silhouette in front of an orange sky
    [49406, 518, 2176, 1042, 4348, 518, 11920, 49407], // the sun low above the horizon
    [49406, 19708, 593, 736, 6244, 49407], // dusk with red clouds
    [49406, 3424, 962, 320, 2473, 49407], // sunset over a river
  ],
  Kind.monument: [
    [49406, 320, 1125, 539, 320, 2921, 49407], // a photo of a fort
    [49406, 320, 1125, 539, 320, 6381, 49407], // a photo of a palace
    [49406, 320, 5726, 12019, 49407], // a historic monument
    [49406, 550, 896, 2441, 3302, 49407], // an old stone gate
    [49406, 518, 16094, 539, 550, 896, 2307, 49407], // the ruins of an old building
    [49406, 320, 19988, 525, 320, 2682, 49407], // a fortress on a hill
    [49406, 320, 15582, 593, 320, 9827, 49407], // a tomb with a dome
    [49406, 518, 24805, 22301, 49407], // the Taj Mahal
    [49406, 320, 7771, 5726, 4730, 49407], // a tall historic tower
    [49406, 320, 15572, 1123, 49407], // a stepwell
    [49406, 518, 8258, 539, 550, 896, 2921, 49407], // the walls of an old fort
    [49406, 896, 30771, 537, 22054, 49407], // old arches and pillars
    [49406, 320, 5455, 2307, 49407], // a heritage building
    [49406, 320, 6381, 21900, 49407], // a palace courtyard
  ],
  Kind.temple: [
    [49406, 320, 1125, 539, 320, 12053, 5620, 49407], // a photo of a Hindu temple
    [49406, 320, 1125, 539, 320, 12694, 49407], // a photo of a mosque
    [49406, 320, 1125, 539, 320, 2735, 49407], // a photo of a church
    [49406, 320, 5620, 4730, 593, 48123, 49407], // a temple tower with carvings
    [49406, 320, 18697, 21850, 49407], // a Buddhist monastery
    [49406, 320, 21999, 5620, 49407], // a Jain temple
    [49406, 2441, 48123, 525, 320, 5620, 2569, 49407], // stone carvings on a temple wall
    [49406, 320, 2045, 3606, 650, 46174, 49407], // a South Indian gopuram
    [49406, 320, 16156, 593, 550, 8884, 49407], // a shrine with an idol
    [49406, 320, 12694, 593, 771, 1076, 590, 49407], // a mosque with minarets
    [49406, 320, 7865, 49407], // a cathedral
    [49406, 320, 3218, 13487, 320, 49407], // a gurdwara
    [49406, 550, 5810, 2172, 3032, 5620, 49407], // an ancient rock cut temple
    [49406, 518, 8222, 539, 320, 1731, 49407], // the statue of a god
  ],
  Kind.street: [
    [49406, 320, 1125, 539, 320, 1305, 2012, 49407], // a photo of a city street
    [49406, 320, 16652, 3980, 1957, 7791, 49407], // a narrow lane between houses
    [49406, 320, 2012, 593, 3399, 537, 6467, 49407], // a street with traffic and shops
    [49406, 550, 896, 2012, 593, 1047, 3941, 49407], // an old street with people walking
    [49406, 15562, 7791, 530, 320, 2012, 49407], // colourful houses in a street
    [49406, 320, 1759, 11320, 530, 320, 1305, 49407], // a road junction in a city
    [49406, 8866, 2528, 320, 2012, 49407], // buildings along a street
    [49406, 320, 4354, 2012, 530, 1762, 49407], // a busy street in India
    [49406, 550, 10329, 49407], // an alley
    [49406, 320, 11002, 20312, 49407], // a residential neighbourhood
  ],
  Kind.market: [
    [49406, 320, 1125, 539, 320, 2196, 593, 25427, 49407], // a photo of a market with stalls
    [49406, 320, 1557, 4396, 14119, 49407], // a shop selling vegetables
    [49406, 320, 20070, 49407], // a bazaar
    [49406, 5190, 537, 14119, 556, 1690, 49407], // fruit and vegetables for sale
    [49406, 320, 2012, 21261, 593, 320, 12058, 49407], // a street vendor with a stall
    [49406, 27787, 539, 21194, 556, 1690, 49407], // baskets of spices for sale
    [49406, 320, 2759, 2196, 49407], // a fish market
    [49406, 1047, 4266, 536, 320, 2196, 49407], // people shopping at a market
    [49406, 26441, 539, 12109, 537, 21194, 49407], // sacks of grain and spices
    [49406, 320, 4055, 2196, 49407], // a flower market
    [49406, 320, 2442, 1557, 49407], // a small shop
  ],
  Kind.flower: [
    [49406, 320, 2660, 1125, 539, 320, 4055, 49407], // a close photo of a flower
    [49406, 4023, 530, 320, 2756, 49407], // flowers in a garden
    [49406, 320, 1452, 593, 4055, 13914, 49407], // a park with flower beds
    [49406, 320, 736, 4055, 49407], // a red flower
    [49406, 320, 3360, 13824, 4055, 49407], // a pink lotus flower
    [49406, 320, 1579, 4055, 593, 1901, 5579, 49407], // a white flower with green leaves
    [49406, 550, 18678, 49407], // an orchid
    [49406, 320, 3568, 49407], // a rose
    [49406, 41002, 896, 4023, 49407], // marigold flowers
    [49406, 21916, 525, 320, 7998, 49407], // blossoms on a branch
    [49406, 320, 2756, 593, 320, 11024, 49407], // a garden with a lawn
  ],
  Kind.food: [
    [49406, 320, 1125, 539, 320, 5135, 539, 1559, 49407], // a photo of a plate of food
    [49406, 550, 3606, 5478, 49407], // an Indian meal
    [49406, 320, 4531, 530, 320, 3814, 49407], // a dish in a bowl
    [49406, 2012, 1559, 49407], // street food
    [49406, 5066, 49407], // bread
    [49406, 8051, 537, 4741, 49407], // curry and rice
    [49406, 7310, 12349, 525, 320, 5135, 49407], // fried snacks on a plate
    [49406, 320, 2418, 9753, 49407], // a sweet dessert
    [49406, 320, 513, 3558, 593, 1346, 2442, 17787, 49407], // a thali with many small bowls
    [49406, 6313, 5066, 593, 8051, 49407], // flat bread with curry
    [49406, 320, 639, 1344, 593, 36261, 49407], // a dosa with chutney
    [49406, 3606, 18045, 49407], // Indian sweets
    [49406, 1559, 1265, 11452, 530, 320, 7437, 49407], // food being cooked in a pan
    [49406, 46489, 49407], // biryani
  ],
  Kind.drink: [
    [49406, 320, 1125, 539, 320, 1937, 539, 3274, 49407], // a photo of a cup of tea
    [49406, 320, 3313, 539, 2453, 49407], // a glass of coffee
    [49406, 320, 3979, 530, 320, 3313, 49407], // a drink in a glass
    [49406, 320, 1937, 537, 42272, 49407], // a cup and saucer
    [49406, 320, 3313, 539, 6916, 49407], // a glass of juice
    [49406, 5205, 3274, 530, 320, 2442, 3313, 49407], // milk tea in a small glass
    [49406, 320, 3153, 3979, 593, 733, 49407], // a cold drink with ice
    [49406, 18884, 49407], // lemonade
    [49406, 320, 2453, 593, 5205, 14587, 49407], // a coffee with milk foam
    [49406, 3274, 530, 320, 8823, 1937, 49407], // tea in a clay cup
    [49406, 320, 40749, 49407], // a teapot
  ],
  Kind.people: [
    [49406, 320, 5352, 539, 320, 2533, 49407], // a portrait of a person
    [49406, 320, 3666, 49407], // a selfie
    [49406, 320, 1771, 539, 1574, 10518, 556, 320, 1125, 49407], // a group of friends posing for a photo
    [49406, 15546, 10518, 49407], // tourists posing
    [49406, 320, 2308, 530, 320, 20261, 49407], // a woman in a sari
    [49406, 320, 786, 593, 320, 48515, 49407], // a man with a turban
    [49406, 320, 3377, 49407], // a couple
    [49406, 320, 9200, 2913, 49407], // a smiling child
    [49406, 46090, 593, 37063, 49407], // hikers with backpacks
    [49406, 320, 8964, 49407], // a bride
    [49406, 320, 2533, 2862, 530, 2184, 539, 320, 1093, 49407], // a person standing in front of a view
    [49406, 320, 1315, 1125, 49407], // a family photo
    [49406, 320, 2308, 9200, 536, 518, 3934, 49407], // a woman smiling at the camera
    [49406, 1237, 1047, 49407], // two people
  ],
  Kind.crowd: [
    [49406, 320, 1125, 539, 320, 3638, 4570, 49407], // a photo of a large crowd
    [49406, 320, 2240, 593, 1346, 1047, 49407], // a festival with many people
    [49406, 320, 26288, 49407], // a procession
    [49406, 1047, 9734, 17111, 9674, 49407], // people throwing coloured powder
    [49406, 550, 6863, 530, 2184, 539, 320, 2170, 49407], // an audience in front of a stage
    [49406, 320, 4570, 536, 320, 5620, 2240, 49407], // a crowd at a temple festival
    [49406, 7089, 539, 1047, 49407], // thousands of people
    [49406, 320, 5809, 49407], // a parade
    [49406, 320, 3066, 49407], // a concert
    [49406, 320, 8289, 9197, 49407], // a religious gathering
  ],
  Kind.train: [
    [49406, 320, 1125, 539, 320, 3231, 49407], // a photo of a train
    [49406, 320, 7856, 2631, 5549, 49407], // a railway station platform
    [49406, 320, 6972, 30439, 49407], // a steam locomotive
    [49406, 550, 5031, 30439, 49407], // an electric locomotive
    [49406, 320, 6784, 3231, 49407], // a metro train
    [49406, 7856, 7579, 49407], // railway tracks
    [49406, 320, 2442, 3965, 3231, 49407], // a small mountain train
    [49406, 518, 2912, 539, 320, 3231, 49407], // the inside of a train
    [49406, 320, 3231, 525, 320, 2465, 49407], // a train on a bridge
    [49406, 320, 1746, 12311, 3231, 49407], // a blue passenger train
  ],
  Kind.road: [
    [49406, 320, 1125, 539, 320, 1615, 525, 320, 1759, 49407], // a photo of a car on a road
    [49406, 550, 5668, 6237, 6805, 49407], // an auto rickshaw
    [49406, 320, 2840, 49407], // a bus
    [49406, 320, 10297, 49407], // a motorcycle
    [49406, 320, 22390, 3965, 1759, 49407], // a winding mountain road
    [49406, 320, 7620, 49407], // a highway
    [49406, 320, 11380, 49407], // a taxi
    [49406, 320, 4629, 525, 518, 1759, 49407], // a truck on the road
    [49406, 320, 16487, 1615, 49407], // a parked car
    [49406, 320, 4481, 537, 1901, 6237, 6805, 49407], // a yellow and green rickshaw
    [49406, 320, 1759, 1417, 518, 5873, 49407], // a road through the mountains
    [49406, 320, 33341, 16487, 638, 518, 1759, 49407], // a motorbike parked by the road
  ],
  Kind.boat: [
    [49406, 320, 1125, 539, 320, 4440, 525, 518, 1573, 49407], // a photo of a boat on the water
    [49406, 320, 4107, 4440, 49407], // a houseboat
    [49406, 320, 9057, 12807, 4440, 49407], // a wooden rowing boat
    [49406, 4935, 10080, 49407], // fishing boats
    [49406, 320, 10278, 49407], // a ferry
    [49406, 10080, 525, 320, 2473, 49407], // boats on a river
    [49406, 320, 11003, 1158, 49407], // a sailing ship
    [49406, 320, 1538, 16652, 4440, 593, 41806, 49407], // a long narrow boat with rowers
    [49406, 10080, 536, 518, 5928, 49407], // boats at the shore
    [49406, 320, 823, 12552, 525, 320, 2553, 49407], // a shikara on a lake
  ],
  Kind.animal: [
    [49406, 320, 1125, 539, 550, 4668, 49407], // a photo of an animal
    [49406, 320, 9706, 49407], // a cow
    [49406, 320, 9465, 49407], // a monkey
    [49406, 320, 3329, 49407], // a bird
    [49406, 550, 10299, 49407], // an elephant
    [49406, 320, 1929, 49407], // a dog
    [49406, 320, 21914, 49407], // a camel
    [49406, 320, 6531, 49407], // a tiger
    [49406, 320, 661, 9463, 868, 49407], // a peacock
    [49406, 320, 8700, 49407], // a deer
    [49406, 320, 9530, 49407], // a goat
    [49406, 320, 14004, 49407], // a squirrel
    [49406, 320, 2368, 49407], // a cat
    [49406, 5250, 49407], // wildlife
    [49406, 320, 8054, 49407], // a buffalo
    [49406, 320, 9738, 49407], // a butterfly
  ],
  Kind.room: [
    [49406, 320, 1125, 539, 320, 2738, 1530, 49407], // a photo of a hotel room
    [49406, 518, 2912, 539, 320, 4489, 49407], // the inside of a restaurant
    [49406, 518, 2912, 539, 320, 2786, 49407], // the inside of a museum
    [49406, 320, 2140, 593, 7993, 49407], // a hall with furniture
    [49406, 320, 2722, 530, 320, 1530, 49407], // a bed in a room
    [49406, 7822, 537, 12033, 530, 320, 4979, 49407], // tables and chairs in a cafe
    [49406, 320, 2815, 1530, 49407], // a living room
    [49406, 320, 2738, 12449, 49407], // a hotel lobby
    [49406, 550, 4219, 1530, 593, 4456, 6888, 49407], // an exhibition room with display cases
    [49406, 320, 8411, 49407], // a bedroom
    [49406, 518, 7305, 539, 320, 2307, 49407], // the interior of a building
    [49406, 320, 8658, 1530, 49407], // a dining room
  ],
  Kind.night: [
    [49406, 320, 1305, 536, 930, 593, 3073, 49407], // a city at night with lights
    [49406, 320, 2307, 4350, 705, 536, 930, 49407], // a building lit up at night
    [49406, 2870, 23424, 536, 930, 49407], // oil lamps at night
    [49406, 10641, 49407], // fireworks
    [49406, 2012, 3073, 536, 930, 49407], // street lights at night
    [49406, 320, 2465, 4350, 705, 536, 930, 49407], // a bridge lit up at night
    [49406, 320, 6381, 593, 3073, 536, 930, 49407], // a palace with lights at night
    [49406, 15472, 530, 518, 3144, 49407], // candles in the dark
    [49406, 320, 14606, 536, 930, 49407], // a skyline at night
    [49406, 320, 930, 1093, 49407], // a night view
    [49406, 15562, 3073, 530, 518, 3144, 49407], // colourful lights in the dark
  ],
  Kind.paper: [
    [49406, 320, 1125, 539, 320, 4500, 49407], // a photo of a ticket
    [49406, 320, 30479, 49407], // a receipt
    [49406, 320, 7978, 15121, 49407], // a printed document
    [49406, 320, 10086, 3511, 49407], // a boarding pass
    [49406, 550, 512, 3386, 49407], // an invoice
    [49406, 320, 43719, 4861, 49407], // a scanned letter
    [49406, 320, 2840, 4500, 49407], // a bus ticket
    [49406, 320, 3231, 4500, 49407], // a train ticket
    [49406, 320, 2504, 539, 4160, 49407], // a page of text
    [49406, 320, 40753, 4861, 49407], // a typed letter
    [49406, 320, 1907, 5589, 530, 638, 2463, 49407], // a form filled in by hand
    [49406, 550, 896, 15121, 49407], // an old document
    [49406, 320, 2886, 49407], // a bill
    [49406, 320, 38356, 2802, 2601, 49407], // a stamped paper card
  ],
  Kind.sign: [
    [49406, 320, 1125, 539, 320, 2292, 1972, 593, 320, 1981, 49407], // a photo of a sign board with a name
    [49406, 320, 1759, 2292, 49407], // a road sign
    [49406, 550, 3204, 1972, 49407], // an information board
    [49406, 320, 6225, 49407], // a menu
    [49406, 320, 7856, 2631, 1981, 1972, 49407], // a railway station name board
    [49406, 320, 1981, 5135, 525, 320, 2569, 49407], // a name plate on a wall
    [49406, 320, 3399, 2292, 49407], // a traffic sign
    [49406, 320, 1557, 2292, 49407], // a shop sign
    [49406, 320, 4481, 1972, 593, 1449, 9181, 49407], // a yellow board with black letters
    [49406, 320, 6683, 1972, 49407], // a notice board
    [49406, 320, 1901, 1759, 2292, 593, 1445, 6130, 49407], // a green road sign with place names
    [49406, 320, 2441, 593, 550, 41127, 49407], // a stone with an inscription
    [49406, 320, 10856, 49407], // a billboard
  ],
  Kind.screen: [
    [49406, 320, 12646, 539, 320, 1951, 49407], // a screenshot of a phone
    [49406, 320, 12646, 539, 320, 4601, 2504, 49407], // a screenshot of a web page
    [49406, 320, 12646, 539, 550, 2231, 49407], // a screenshot of an app
    [49406, 320, 11639, 652, 4879, 49407], // a computer window
    [49406, 320, 5847, 6225, 49407], // a software menu
    [49406, 320, 7031, 18753, 49407], // a user interface
    [49406, 320, 12646, 539, 320, 3923, 49407], // a screenshot of a map
    [49406, 320, 2402, 525, 320, 1951, 3750, 49407], // a chat on a phone screen
    [49406, 320, 19768, 4879, 49407], // a browser window
    [49406, 320, 14345, 11639, 652, 3750, 49407], // a desktop computer screen
    [49406, 320, 18628, 2504, 49407], // a settings page
  ],
  Kind.craft: [
    [49406, 320, 1125, 539, 24326, 49407], // a photo of textiles
    [49406, 11192, 49407], // jewellery
    [49406, 18396, 49407], // pottery
    [49406, 17812, 559, 3767, 530, 320, 1557, 49407], // handicrafts in a shop
    [49406, 3524, 840, 49407], // bangles
    [49406, 320, 9743, 20261, 593, 320, 3878, 6177, 49407], // a silk sari with a golden border
    [49406, 28475, 49407], // puppets
    [49406, 320, 15127, 9057, 5274, 49407], // a carved wooden figure
    [49406, 320, 19830, 7447, 49407], // a woven pattern
    [49406, 8823, 8739, 49407], // clay figures
    [49406, 320, 6032, 3086, 49407], // a folk painting
    [49406, 320, 6433, 20431, 49407], // a painted vase
    [49406, 320, 7385, 49407], // a necklace
    [49406, 9057, 7162, 49407], // wooden toys
    [49406, 22381, 14559, 49407], // embroidered cloth
    [49406, 320, 4044, 16387, 593, 28968, 49407], // a metal vessel with ornaments
  ],
};
