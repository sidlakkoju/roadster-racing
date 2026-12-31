# Porsche 911 GT3 RS (992): reference data

The game's car is the 992 generation (2023 on) in its standard road configuration, without the Weissach package. How the model is built is in its [log](../../art/cars/gt3rs/LOG.md).

**Branding.** Full branding (crest, PORSCHE script, GT3 RS lettering, the real name in menus) is for this private build. Keep all of it behind `show_branding` on the car definition, so it can be removed in one step before the game is ever shared or published. The iOS game and controller only drop "Tesla" and "Porsche" from the names they show; the models keep their badges. `PHONE_RACER_PLAIN_CARS=1` shows those names anywhere.

## Sources

From Porsche's 992 GT3 RS press kit and Porsche's model pages ([press kit](https://download.newsroom.porsche.com/dam/jcr:1d390f77-93c3-49c0-89c7-634f5f02b26a/S22_3515_en.pdf), [porsche.com](https://porsche.com/canada/en/models/911/911-gt3-rs)), with secondary sources where noted. Where sources disagree, Porsche's figure wins.

| Quantity | Value | Notes |
|---|---|---|
| Length | 4,572 mm | |
| Width | 1,900 mm without mirrors, 2,027 mm with mirrors | |
| Height | 1,322 mm | most likely at the wing, not the roof (see the [model log](../../art/cars/gt3rs/LOG.md)) |
| Wheelbase | 2,457 mm | |
| Front track | 1,630 mm | press kit (one spec site says 1,601) |
| Rear track | 1,582 mm | press kit (one spec site says 1,553) |
| Ground clearance | about 100 mm | steel suspension |
| Kerb weight (DIN) | 1,450 kg | already the game's mass |
| Weight distribution | about 39% front / 61% rear | official figure is for the 991.2 GT3 RS ([spec sheet](https://newsroom.porsche.com:443/dam/jcr:e00c2789-42c7-4dab-a818-a732003194b0/2019_911_GT3_RS_Technical_Specifications.pdf.PDF)); no official 992 figure found |
| Tyres | 275/35 R20 front, 335/30 R21 rear | |
| Tyre radius (computed) | 0.350 m front, 0.367 m rear | rim radius + sidewall |
| Downforce | 409 kg at 200 km/h, 860 kg at 285 km/h | already in the game's aero model |
| Aero balance | about 30% front / 70% rear | Porsche GT boss Andreas Preuninger's stated ideal |
| Engine | 4.0 l flat-six, 386 kW (525 PS), 465 Nm, 9,000 rpm, 7-speed PDK | see [handling and active aero](GT3RS_AERO.md) |

Front and rear overhangs, the screen and roof line, and the wing height are not published. They were measured from photos.

Two values in the physics follow from the table:

- **Centre of mass:** for 39/61, `com_forward` = 0.39 × wheelbase − wheelbase/2 = −0.27 m (behind the wheelbase midpoint).
- **Inertia:** a 911-sized car has a yaw inertia of roughly 2,000–2,500 kg·m². The `inertia_*` box is sized for that, not for the body.
