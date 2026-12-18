# SKYPORT: Planes & Hangars

**Version 1.0** · for GTA VI 1.0.2.1 · needs [VISE](#what-you-need) 0.6.2 or newer

Buy planes, helicopters and jets from an app on your in-game phone, keep them at hangars you own, and make them yours with paint, wraps and engine upgrades. Everything is saved in your story save.

![The SKYPORT app](images/skyport-shop.png)

## What you get

- **The SKYPORT app on your phone.** 17 aircraft with pictures and prices, your garage, your hangars. Buying happens in the app.
- **Four hangars** at four airfields, from a dirt strip to Vice City Airport.
- **Your aircraft waits at your hangar,** parked out front with its nose to the way out. Helicopters always stand in the open, with room for the blades.
- **Paint & upgrades.** Body colour, seat colours, wraps, graphics and a flight number, plus three engine stages and a reinforced body. Each choice is put on your real aircraft first, and you only pay to keep it.
- **Return to hangar.** Left it on a beach somewhere? Have it brought back to its hangar for a fee.
- **Aircraft stay yours.** Leave one near your hangar and it is parked there once you go. Leave it far away and it stays where you left it, with an icon on the map.
- **Your hangar is your hangar.** The game's own aircraft are kept off your spots, and people at the airfield leave you alone.
- **Airliners** have a button by the nose to climb into the cockpit.

| Your garage | An aircraft of yours | Choosing a hangar |
|---|---|---|
| ![Your garage](images/skyport-garage.png) | ![An aircraft of yours](images/skyport-aircraft.png) | ![Choosing a hangar](images/skyport-hangars.png) |

## Hangars

A hangar holds one big aircraft, or two small ones.

| Hangar | Where | Takes | Price |
|---|---|---|---:|
| Kelly County Airfield | Kelly County | Light planes and helicopters | $4,000 |
| Southpoint Airfield | Near the Keys | Light planes and helicopters | $5,500 |
| Edwards Airport | Watson Bay | Up to private jets | $8,500 |
| Vice City Airport | Vice City | Up to airliners | $12,000 |

## Aircraft

| Aircraft | Kind | Price |
|---|---|---:|
| Bottcher Duster | Biplane | $60,000 |
| Lapwing Mallard | Stunt plane | $85,000 |
| Lapwing Mammatus | Propeller | $110,000 |
| Lapwing 300-H | Crop duster | $130,000 |
| Nagasaki Sea Sparrow | Helicopter | $150,000 |
| Mammoth Dodo | Seaplane | $170,000 |
| Buckingham Maverick | Helicopter | $230,000 |
| Bottcher Buzzard | Helicopter | $270,000 |
| Decker Crake | Helicopter | $330,000 |
| Lapwing Streamer 216-C | Twin propeller | $380,000 |
| Buckingham SuperVolito | Helicopter | $500,000 |
| Buckingham Swift | Helicopter | $620,000 |
| Buckingham Volatus | Helicopter | $780,000 |
| Buckingham Shamal | Private jet | $950,000 |
| Lapwing Nimbus | Private jet | $1,200,000 |
| Bottcher 015A | Airliner | $1,500,000 |
| Bottcher 020 | Airliner | $1,850,000 |

Selling an aircraft back pays 60% of its price.

## Paint & upgrades

Open your aircraft in the app's garage while you stand near it.

| Make it yours | Colours |
|---|---|
| ![Make it yours](images/skyport-make-it-yours.png) | ![Colours](images/skyport-colours.png) |

- **Body colour:** one colour for the whole aircraft, as the game paints them.
- **Seats:** seats and trim inside.
- **Wraps and graphics:** the game's own prints for that model.
- **Flight number,** on the models that carry one.
- **Engine:** three stages, each a real step up in power and top speed.
- **Reinforced body.**

Paint costs from $100 to a few thousand dollars, by the price of the aircraft. A factory wrap comes off when you choose a body colour that it would hide, and the app says so before you pay. A wrap you paid for is never taken off for you.

The Sea Sparrow, Streamer 216-C, Dodo and Crake have no paint in the game's files: they get the engine and the reinforced body only.

## What you need

- GTA VI for PC, version 1.0.2.1, in a build that loads VISE mods.
- **VISE 0.6.2 or newer** (the script loader these mods run on), with its `scripts\lib` folder in place.

## Install

1. Close the game.
2. Copy the `bin` folder from this download into your game build's folder, next to the `bin` that is already there. Say yes to merging the folders.
3. Start the game. SKYPORT is on the phone's home screen.

It works beside [MARINA: Boats & Docks](../marina-boats-and-docks).

## Remove

Close the game and delete `bin\scripts\planes_and_hangars.luau`, `bin\scripts\planes_and_hangars` and `bin\scripts\lib\hangar`. Your story save keeps working.

## Settings

`bin\scripts\lib\hangar\config.luau`:

- `PAINT = false` switches paint and upgrades off.
- `MAP_ICONS`: `"mod"` (the mod's icons), `"game"` (the game's own) or `"off"`.
- `TEST = true` makes everything about $10 with quick delivery, for trying the mod out.

## Good to know

- **Save your game** to keep what you bought.
- The game does not let a mod delete an aircraft. A sold or replaced one is hidden and drops out of the world. At most 24 are left over in one session; after that, new aircraft wait until the game is restarted.
- A new aircraft may take a few seconds to appear at its hangar while its paint goes on, and there can be small hitches during that time.
- A helicopter's rotor blades jump when you look through colours.
- If something goes wrong, the mod writes what it did to `bin\vise.log`.

## Credits

Aircraft names are the game's own (Rockstar Games / Take-Two Interactive). This repository holds no game files or game pictures. This is a fan mod, not connected to or approved by them.
