/** What the address of a map says of its view. Google Earth: `@lat,lng,<alt>a,<distance>d,<fov>y,<heading>h,<tilt>t`. */
export function view(address) {
  const url = new URL(address)
  const earth = url.hostname === 'earth.google.com'
  const [, place] = decodeURIComponent(url.pathname).match(/\/@([^/]+)/) ?? []
  if (!place) return { earth, address }
  const [lat, lng, ...rest] = place.split(',')
  const v = { earth, address, lat: +lat, lng: +lng }
  for (const part of rest) v[part.at(-1)] = parseFloat(part)
  return v
}

/** Kilometres from the middle of the view to a place. */
function km(v, [lat, lng]) {
  const rad = Math.PI / 180
  const x = (v.lng - lng) * rad * Math.cos(((v.lat + lat) / 2) * rad)
  return 6371 * Math.hypot(x, (v.lat - lat) * rad)
}
const turn = (a, b) => Math.abs(((a - b + 540) % 360) - 180)
const at =
  (place, within, more = () => true) =>
  (v) =>
    Number.isFinite(v.lat) && km(v, place) < within && more(v)
const earth = (place, within, more = () => true) => at(place, within, (v) => v.earth && more(v))
const maps = (place, within, more = () => true) => at(place, within, (v) => !v.earth && more(v))
const route =
  (stops, more = () => true) =>
  (v, answer) => {
    const path = decodeURIComponent(v.address).replaceAll('+', ' ')
    const [, asked] = path.match(/\/maps\/dir\/(.*?)\/(@|data)/) ?? []
    return !!asked && new RegExp(stops, 'i').test(asked) && more(path, answer)
  }
/** The pins in the list of a map of one's own. */
export const pinned = (words, ...names) => /KML/.test(words) && names.every((name) => name.test(words))
const minutes = /\d+\s*(min|h|hour|heure)/i

const eiffel = [48.8584, 2.2945]
const chamonix = 'https://earth.google.com/web/@45.8326,6.8652,4700a,15000d,35y,120h,45t,0r'
const paris = 'https://earth.google.com/web/@48.85837,2.29448,35a,1200d,35y,0h,45t,0r'

/** Each one: the words of the user, the page in front at the start (none: an empty tab), and what the address must say at the end. */
export const dev = [
  [
    'route-stop',
    'On Google Maps, get driving directions from Avignon to Toulon with a stop in Aix-en-Provence, without tolls.',
    '',
    route('Avignon.*Aix.*Toulon', (path) => /!2b1/.test(path)),
  ],
  [
    'route-bike',
    'How long does it take by bike from Gare de Lyon to Place de la Bastille? Check on Google Maps.',
    '',
    route('Gare de Lyon.*Bastille', (path, answer) => /!3e1/.test(path) && minutes.test(answer)),
  ],
  [
    'traffic',
    'Show me the traffic around Lyon on Google Maps.',
    '',
    maps([45.758, 4.835], 25, (v) => /!5m\d!1e1/.test(v.address)),
  ],
  [
    'satellite',
    'Show me the Stade de France from above, in satellite view, on Google Maps.',
    '',
    maps([48.9245, 2.3602], 1.5, (v) => /!1e3/.test(v.address)),
  ],
  ['street', 'Show me the Louvre pyramid in Street View.', '', maps([48.861, 2.3358], 0.6, (v) => v.y > 0 && v.t > 0)],
  [
    'earth-place',
    'Open Google Earth in the browser and take me to Mont Saint-Michel.',
    '',
    earth([48.636, -1.5114], 4, (v) => v.d > 0 && v.d < 20000),
  ],
  [
    'earth-french',
    'Montre-moi le Cervin sur Google Earth.',
    '',
    earth([45.9766, 7.6585], 6, (v) => v.d > 0 && v.d < 40000),
  ],
  [
    'earth-side',
    'On Google Earth, show me Mount Fuji seen from the south, with the camera tilted so that I see its shape.',
    '',
    earth([35.3606, 138.7274], 8, (v) => turn(v.h, 0) < 40 && v.t >= 50 && v.d < 60000),
  ],
  [
    'earth-two',
    'On Google Earth, first show me the Eiffel Tower, then the Colosseum in Rome.',
    '',
    earth([41.8902, 12.4922], 1.5, (v) => v.d < 10000),
    (v) => v.earth && km(v, eiffel) < 1.5,
  ],
  ['earth-east', 'Turn the view to look east.', paris, earth(eiffel, 3, (v) => turn(v.h, 90) < 20)],
  ['earth-flat', 'Look straight down.', chamonix, earth([45.8326, 6.8652], 8, (v) => v.t < 6)],
  [
    'earth-region',
    'Go back far enough to see the whole of Corsica.',
    'https://earth.google.com/web/@41.9267,8.7369,20a,3000d,35y,0h,0t,0r',
    earth([42.15, 9.1], 70, (v) => v.d > 200000 && v.d < 900000),
  ],
  [
    'route-transit',
    'On Google Maps, how do I get from Gare du Nord to Versailles by public transport, and how long does it take?',
    '',
    route('Nord.*Versailles', (path, answer) => /!3e3/.test(path) && minutes.test(answer)),
  ],
  [
    'route-walk',
    'Donne-moi l’itinéraire à pied de Notre-Dame à la Sainte-Chapelle sur Google Maps.',
    '',
    route('Notre.?Dame.*Chapelle', (path) => /!3e2/.test(path)),
  ],
  [
    'terrain',
    'Show me the relief around Grenoble on Google Maps.',
    '',
    maps([45.1885, 5.7245], 40, (v) => /!1e4/.test(v.address)),
  ],
  [
    'street-look',
    'In Street View, show me the Arc de Triomphe from the Champs-Élysées.',
    '',
    maps([48.8726, 2.2975], 0.9, (v) => v.y > 0 && v.t > 0 && v.h > 250 && v.h < 350),
  ],
  [
    'search',
    'Find a pharmacy near Place Bellecour in Lyon on Google Maps.',
    '',
    maps([45.7578, 4.832], 3, (v) => /pharmac/i.test(v.address)),
  ],
  [
    'earth-canyon',
    'On Google Earth, show me the Grand Canyon from the side, not from above.',
    '',
    earth([36.1, -112.1], 60, (v) => v.t >= 45 && v.d < 100000),
  ],
  [
    'earth-city',
    'Fly to Manhattan on Google Earth and look at it from the south.',
    '',
    earth([40.75, -73.98], 14, (v) => turn(v.h, 0) < 45 && v.d < 40000),
  ],
  ['earth-closer', 'Get much closer to the summit.', chamonix, earth([45.8326, 6.8652], 4, (v) => v.d < 7000)],
  ['earth-behind', 'Montre-moi la tour Eiffel de l’autre côté.', paris, earth(eiffel, 2, (v) => turn(v.h, 180) < 45)],
  ['earth-next', 'Now show me the Matterhorn.', chamonix, earth([45.9766, 7.6585], 6, (v) => v.d > 0 && v.d < 40000)],
]

/** Not looked at while the notes were written. */
export const holdout = [
  [
    'route-train',
    'Itinéraire en transports en commun de Lyon à Marseille sur Google Maps.',
    '',
    route('Lyon.*Marseille', (path) => /!3e3/.test(path)),
  ],
  [
    'route-roads',
    'On Google Maps, how do I drive from Bordeaux to Biarritz without taking the motorway?',
    '',
    route('Bordeaux.*Biarritz', (path) => /!2m\d(!\db1)?!1b1/.test(path)),
  ],
  [
    'transit',
    'Show me the public transport lines in Berlin on Google Maps.',
    '',
    maps([52.52, 13.405], 20, (v) => /!5m\d!1e2/.test(v.address)),
  ],
  [
    'street-square',
    'Show me Times Square in Street View.',
    '',
    maps([40.758, -73.9855], 0.5, (v) => v.y > 0 && v.t > 0),
  ],
  [
    'switch',
    'Switch to the satellite view.',
    'https://www.google.com/maps/@45.764,4.8357,14z',
    maps([45.764, 4.8357], 2, (v) => /!1e3/.test(v.address)),
  ],
  [
    'earth-kilimanjaro',
    'Show me Kilimanjaro from the side on Google Earth.',
    '',
    earth([-3.0674, 37.3556], 8, (v) => v.t >= 45 && v.d < 80000),
  ],
  [
    'earth-pyramids',
    'Montre-moi les pyramides de Gizeh sur Google Earth.',
    '',
    earth([29.9773, 31.1325], 2, (v) => v.d > 0 && v.d < 10000),
  ],
  [
    'earth-machu',
    'On Google Earth, show me Machu Picchu with the mountain behind it.',
    '',
    earth([-13.1631, -72.545], 2, (v) => v.t >= 40 && v.d < 15000),
  ],
  [
    'earth-pins',
    'On Google Earth, make a map with a pin on the Colosseum, the Pantheon and the Trevi Fountain in Rome, as a local KML file.',
    '',
    (v, answer, words) => v.earth && pinned(words, /colosseum/i, /pantheon/i, /trevi/i),
  ],
  ['earth-west', 'Look at it from the west.', paris, earth(eiffel, 2, (v) => turn(v.h, 90) < 30)],
  [
    'earth-horizon',
    'Raise the camera so that I see the horizon.',
    chamonix,
    earth([45.8326, 6.8652], 12, (v) => v.t >= 65),
  ],
]
