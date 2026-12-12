# Glosář českého překladu FU

Závazný pro všechny položky v `translations/fu_cs.json`. Při sporu má přednost tento soubor,
ne vkus překladatele. Doplňuje se při každé fázi (T1 názvy, T2 popisy, T3 questy).

## Konvence

- **Velká písmena**: české názvy mají velké jen první písmeno a vlastní jména
  („Železná truhla“, „Zerchesiová slitina“, „Lodní dveře Avali“). Ne anglické Title Case.
- **Délka**: `shortdescription` se zobrazuje v úzkých slotech. Český název nemá být o víc než
  ~30 % delší než anglický. Kde to nejde, zkrať (vynech „Block“ → „blok“, použij přídavné jméno).
- **Slovosled**: materiál jako přídavné jméno před podstatným („Wolframový štít“), vlastní jméno
  frakce/rasy za podstatným nebo jako přídavné („Postel Avali“, „Apexská lampa“).
- **Rod a pád**: přídavná jména se shodují s podstatným jménem („Malá dřevěná židle“).
- **Značky**: `^orange;…^reset;`, `\n` a glyfy `` zůstávají přesně na místě, počet `^` musí
  sedět s originálem (build to kontroluje). „Beacon: ^orange;Dark Cave^reset;“ →
  „Maják: ^orange;Temná jeskyně^reset;“.
- **Čísla, Mk, římské číslice, zkratky** (FTL, NPC, MKII, A-7C, S.A.I.L): beze změny.
- **Vlastní jména unikátních zbraní, lodí, postav** („2 Zip 2 Furious“, „Quietus“): beze změny,
  pokud nejde o průhledné anglické spojení (pak přeložit).
- **Stav**: položky přeložené agentem mají `status: "draft"`; `done` až po lidské kontrole.
  Build generuje patche pro `draft` jen s přepínačem `--include-draft` (testovací build).

## Nepřekládané termíny (ponechat)

Rasy a frakce: Apex, Avian, Floran, Glitch, Hylotl, Novakid, Avali, Nightar, Skath, Mantizi,
X'ian, Thelusian, Aen, Fenerox, Vel'uuish, Elder, Precursor, Miniknog, Lunari, Protectorate →
**Protektorát** (jediná výjimka, zavedené).

FU materiály a prvky: Aegisalt, Ferozium, Violium, Solarium, Durasteel, Zerchesium, Telebrium,
Densinium, Irradium, Xithricite, Penumbrite, Pyreite, Isogen, Aetherium, Aether, Effigium,
Trianglium, Nocxium, Exonite, Erchius, Quietus, Microformer → **Mikroformer**, Terraformer →
**Terraformer**, Mech → **Mech**, Booster → **Booster**, Spawner → **Spawner**.

Přídavné jméno z FU materiálu tvoř příponou -ový/-ová/-ové: aegisaltový, feroziový, violiový,
solariový, durasteelový, zerchesiový, telebriový, densiniový, irradiový, xithricitový,
penumbritový, pyreitový, isogenový, aetheriový, effigiový, triangliový, nocxiový, exonitový,
erchiový, lunarijský, precursorský, elderský, nightarský, skathský.

Rasy jako přídavná jména: apexský, avianský, floranský, glitchský, hylotlský, novakidský,
lidský (Human), avalijský (Avali), protektorátní.

## Překládané termíny

| EN | CS | Pozn. |
|---|---|---|
| Iron / Copper / Silver / Gold / Platinum | železo / měď / stříbro / zlato / platina | adj. železný, měděný, stříbrný, zlatý, platinový |
| Tungsten / Titanium / Steel / Carbon | wolfram / titan / ocel / karbon | adj. wolframový, titanový, ocelový, karbonový |
| Ore / Alloy / Bar / Plate / Block / Panel | ruda / slitina / ingot / deska / blok / panel | |
| Seed / Ore Detector / Dye | semínko / detektor rudy / barvivo | |
| Door / Hatch / Gate / Window / Wall / Platform | dveře / poklop / brána / okno / zeď / plošina | Wall u dekorace = „nástěnný …“ |
| Table / Desk / Counter / Chair / Stool / Couch / Bed / Bunk | stůl / psací stůl / pult / židle / stolička / pohovka / postel / palanda | |
| Chest / Locker / Cabinet / Dresser / Drawers / Bookcase / Fridge / Nightstand | truhla / skříňka / skříň / komoda / zásuvky / knihovna / lednice / noční stolek | |
| Lamp / Light / Lantern / Torch / Pillar / Support Beam | lampa / světlo / lucerna / pochodeň / sloup / nosník | |
| Sign / Banner / Flag / Statue / Painting / Display / Rack | cedule / prapor / vlajka / socha / obraz / vitrína / stojan | |
| Pot / Jar / Basket / Box / Crate / Barrel / Pod | květináč (rostliny) nebo hrnec / sklenice / koš / krabice / bedna / sud / modul (drop pod = výsadkový modul) | |
| Teleporter / Console / Switch / Detector / Station / Terminal | teleportér / konzole / spínač / detektor / stanice / terminál | |
| Rifle / Pistol / Shotgun / Sniper Rifle / Machine Gun / Launcher / Cannon / Bow | puška / pistole / brokovnice / odstřelovací puška / kulomet / raketomet (rocket) nebo odpalovač / kanón / luk | |
| Broadsword / Longsword / Shortsword / Dagger / Katana / Rapier | široký meč / dlouhý meč / krátký meč / dýka / katana / rapír | |
| Spear / Shortspear / Hammer / Axe / Greataxe / Mace / Whip / Scythe | kopí / krátké kopí / kladivo / sekera / velká sekera / palcát / bič / kosa | |
| Staff / Wand / Quarterstaff / Shield / Blade / Knife / Gun | hůl / hůlka / bojová hůl / štít / čepel / nůž / zbraň | |
| Helm, Helmet / Mask / Hat / Hood | helma / maska / klobouk / kápě | |
| Chestpiece, Chest (armor) / Suit / Armor | kyrys / oblek / zbroj | u armor „chest“ = „hrudní plát“ jen pokud je potřeba rozlišit |
| Greaves, Legs, Leggings / Pants / Boots | nohavice / kalhoty / boty | |
| Collar (pet) / Collar (clothing) | obojek / límec | |
| Bee / Queen / Drone / Honey / Honeycomb / Hive | včela / královna / trubec / med / plástev / úl | „Aquarum Drone“ → „Trubec Aquarum“ |
| Crystal / Slime / Gel / Flesh / Bone / Tendrils | krystal / sliz / gel / maso (tkáň) / kost / chapadla | |
| Fuel / Energy / Power / Juice / Soup / Stew | palivo / energie / energie (power core = energetické jádro) / džus / polévka / guláš |
| Contract / Schematics / Blueprint / Bundle / Set / Letter | smlouva / plány / schéma / balíček / sada / dopis | |
| Small / Tiny / Medium / Large / Huge | malý / drobný / střední / velký / obrovský | |
| Ornate / Ancient / Dark / Golden / Wooden / Cute / Cosmic | zdobený / starobylý / temný / zlatý / dřevěný / roztomilý / kosmický | |
| Prismatic / Shadowy / Sloped / Broken / Empty / Rare / Common | prizmatický / stínový / šikmý / rozbitý / prázdný / vzácný / běžný | |
| Advanced / Perfect / Dense / Hi-tech / Medieval / Young / Double / Alien | pokročilý / dokonalý / hutný / hi-tech / středověký / mladý / dvojitý / mimozemský | |
| Ship / Crew / Player / Lab / Storage / Frame / Beam / Field | loď (lodní …) / posádka / hráč / laboratoř / sklad / rám / paprsek / pole | |
| Beacon / Arena / Keep / Library / Cave / Hunting | maják / aréna / tvrz / knihovna / jeskyně / lov (lovecký) | |
| Turn in the quest! / A Rock / Strange Map | Odevzdej úkol! / Kámen / Podivná mapa | |
| Burrower / Burrower Segment / Burrower Tail | Vrtavec / Článek vrtavce / Ocas vrtavce | příšera |
| Sharp Spikes / Bioluminescent mushroom | Ostré hroty / Bioluminiscenční houba | |

## Rozhodnutí z T1 (závazná pro další fáze)

| EN | CS | Pozn. |
|---|---|---|
| X Door Prop / X Double Door Prop | X dveře (kulisa) / X dvoukřídlé dveře (kulisa) | jednotný tvar, „(kulisa)“ vždy na konci |
| X Snowbody / Snowbottom / Snowhead | X tělo / spodek / hlava sněhuláka | |
| Rock / Stone | hornina / kámen | |
| Lance / Dirk / Sledge | píka / dirk / bourací kladivo | |
| Machine Pistol / SMG / Riot Gun / Needler | automatická pistole / samopal / zásahová zbraň / jehlovka | |
| Wall Bed / Wall Bunk / End Table | sklápěcí postel / nástěnné lůžko / příruční stolek | |
| Medical Kit / Medicine Cabinet | zdravotnická souprava / lékárnička | |
| Schematics (Power) / (Energy) | plány (výkon) / (energie) | |
| Brazier / Spacefarer / Pufferfish | žhavnice / vesmírník / čtverzubec | |
| Eldritch / Hellfire / Frontier / Corsair / Cultist / Enforcer | zlověstný / pekelný / pohraniční / korzárský / kultistický / vymahačský | |
| Impervium / Plasteel / Dynast | imperviový / plasteelový / dynastský | |
| Kirhos, Kirhosi, Peglaci, Mantizi, Cat, Xi (jména ras bez adjektiva) | podstatné jméno + jméno: „Lodní dveře Kirhos“ | |
| Young X Queen (včely) | Mladá královna X (typ včely zůstává anglicky, jen Honey → medová) | |
| Tech: Air Dash / Blink / Screw Attack / Rig | Vzdušný dash / Blink / Screw Attack / souprava | |
| Uncommon / Rare | neobvyklý / vzácný | |
| Unikátní jména zbraní a postav (Stynger, Striker, Manstopper, Bella Morte, Assail, Mercy…) | beze změny | |

## T2: popisy (`description`) a rasové popisy

- **`description`**: neutrální vypravěč, krátké věty, zachovat humor originálu. Čísla, procenta,
  statistiky, `\n` a `^color;…^reset;` značky zůstávají přesně na místě. Názvy předmětů v textu
  používej podle glosáře a T1 (stejný tvar jako název předmětu).
- **Rasové popisy** jsou komentář postavy hráče dané rasy. Hlas musí sedět:
  - **apexDescription**: vědecký, věcný, suchý; odkazy na Miniknog, experimenty, laboratoř.
  - **avianDescription**: zbožný, vznešený; odkazy na Kluexe, chrámy, oblohu, hřích pozemské vazby.
  - **floranDescription**: Floran mluví o sobě ve třetí osobě („Floran chce…“), syčí
    (zdvojené/ztrojené s: „sss“, „masso“, „krásssné“), jednoduché věty, lov, maso, rostliny.
  - **glitchDescription**: každá věta začíná emocí a tečkou („Zvědavý. …“, „Pobavený. …“,
    „Znepokojený. …“), robotický, středověký slovník (hrad, rytíř, kovář).
  - **humanDescription**: ležérní, vtipný, popkulturní narážky, občas sarkasmus.
  - **hylotlDescription**: uhlazený, poetický, zdvořilý; estetika, harmonie, oceán, umění.
  - **novakidDescription**: kovbojský slang, hovorový („Jéje“, „parťáku“, „kraj“, „saloon“),
    krátké, přímé.
- **Délka**: popisy nejsou omezené slotem, ale drž se do ~+35 % délky originálu; tooltip
  zalamuje sám.
- **Oslovení hráče**: druhá osoba jednotného čísla (ty), ne vykání.
- **Rod**: pokud věta popisuje předmět, shoda s rodem českého názvu předmětu; pokud mluví
  postava o sobě, mužský rod neutrálně (hráč může být kdokoli, čeština to jinak neumí).

### T2: statové popisky a opakované fráze (závazné)

| EN | CS |
|---|---|
| Type / Tier | Druh / Stupeň |
| Base Damage / Rate of Fire / Energy per Shot / Range: short, medium, long | Základní poškození / Kadence / Energie na výstřel / Dosah: krátký, střední, dlouhý |
| Madness Gain / Shadow Taint | Nárůst šílenství / Stínová skvrna |
| Extractable / Crushable / Smeltable / Siftable | Extrahovatelné / Drtitelné / Tavitelné / Prosívatelné |
| Hunting weapon / Heals / Empower | Lovecká zbraň / Léčí / Zesílení |
| X Res / X Immunity | Odolnost proti X / Imunita vůči X (zkratka „odol.“ jen kde je v EN „Res“) |
| Drunk / Hammered | Opilost / Namol |
| Frostburn / Burning / Poisoned | Omrzliny / Hoření / Otrava |
| Counts as a deed / Crew +1 / Crew Bunk | Počítá se jako listina / Posádka +1 / Palanda pro posádku |
| BYOS / BYOS Only / FTL / EPP / Tricorder | BYOS / Jen BYOS / FTL / EPP / Tricorder (beze změny) |
| Logic gates: NOT/AND/OR/XOR Gate, Data Latch, Persistent Switch | hradlo NOT/AND/OR/XOR, datová západka, trvalý spínač |
| Thruster / Sub-light thruster | tryska / podsvětelná tryska |
| Precursors / Ancients / Old ones | Precursoři / Prastaří / Prastaří |
| Bee types (Aquarum, Crystalwing, Reaper…) | jméno typu zůstává: Včela/Trubec/Královna X, Mladá královna X |
| Placeholders `<itemName>`, `<current>`, `<required>`, `<beeData>` | beze změny |
| Tech names (Screw Attack, Phase Sprint, Flutter Jump, Grav Rain, Blink) | beze změny; Air Dash → Vzdušný dash |

## T3: questy, codex, rádiové zprávy, statusové efekty, UI

- **Questy (`questtemplate`: title, text, completionText)**: pokyny hráči v 2. osobě („Postav…“, „Přines…“), stručné, imperativ. Názvy questů krátké, bez tečky. Odkazy na předměty v `^orange;…^reset;` značkách používej podle T1 názvů (stejný tvar). `completionText` je reakce po splnění, hovorová.
- **Rádiové zprávy (`radiomessages`)**: mluví S.A.I.L. (lodní AI, věcná, lehce suchý humor) nebo FU postava; 2. osoba, ty.
- **Codex (`codex`: title, text)**: vyprávěcí texty, knižní styl, delší souvětí jsou v pořádku; odstavce a `\n` zachovat přesně; čísla dílů („#1“) beze změny.
- **Statusové efekty (`statuseffect`: label)**: velmi krátké štítky do ikony (do ~20 znaků), bez tečky, podstatné jméno („Otrava“, „Zpomalení“, „+40 % energie“ → „Energie +40 %“ je OK, mezera před % podle češtiny jen pokud se vejde; jinak „+40% energie“).
- **UI (`config`: caption, label, title, subtitle)**: krátké, bez tečky, velké jen první písmeno („Informace“, „Výzkum“, „Zavřít“). Zkratky jako „Mk“, „EPP“, „FTL“ beze změny.
- **Cinematics / species / npctype**: popisy ras a postav v 3. osobě, neutrální vypravěč.
- **Augmenty (`augment`: displayName)**: název augmentu, krátký, podle T1 stylu („Augment: Odolnost proti ohni“ pokud EN má „Augment:“).
- Značky, `\n`, čísla, procenta a zástupné symboly (`<itemName>`, `<quest.parameters…>`) beze změny.

## Lore: frakce, kasty, místa a postavy (závazné pro FU i vanilla)

Doplněno po T3/T4, protože agenti volili různé tvary. Platí pro všechny další dávky.

| EN | CS |
|---|---|
| Terrene Protectorate / Protector / Grand Protector | Pozemský Protektorát / protektor / Velký protektor |
| Ark / Outpost (the Outpost) | Archa / Základna |
| Ancients / Precursors | Prastaří / Precursoři |
| Peacekeepers' Guild / Peacekeeper | Cech strážců míru / strážce míru |
| Miniknog / Big Ape / Resistance (Apex) | Miniknog / Velký Opičák / Odboj |
| Kluex / Grounded / Stargazers / Flightless / Ascended, Ascension / Avosian (Avian) | Kluex / Přízemní / Hvězdopravci / Nelétaví / Vzestoupení, Vzestup / Avosian |
| Tomb, Tombkeeper (Avian) | hrobka, strážce hrobky |
| Greenfinger(s) / Hunt, Great Hunt / Ring of Thorns (Floran) | zelenoprst(i) / lov, Velký lov / Trnový kruh |
| Floating city / Kingdom (Hylotl, Glitch) | plovoucí město / království |
| Baron / Frontier (Novakid) | baron / pohraničí |
| Cultists / Occasus / The Ruin | kultisté / Occasus / Ruin |
| Flesh Reapers / Fleshreaper | žnci masa / žnec masa |
| Wanderers | Poutníci |
| Erchius Horror | Erchiová hrůza |
| Names of characters (Esther Bright, Asra Nox, Koichi, Nuru, Lana Blake, Tonauac, Penguin Pete, Baron, Greg) | beze změny, skloňovat česky (Esther, Asry Nox, Koichiho, Nuru) |
| Avoscript / Avolite / Celestial Tower / Ascendant | Avoskript / avolit / Nebeská věž / Vzestoupený |
| Rainbow Rogues / Wrangler / Sovereign Temple | Duhoví zbojníci / honák / Chrám Panovníka |
| Matter Manipulator / Bounty Board / Mech Bay | Manipulátor hmoty / Nástěnka odměn / Hangár mechů |
| Glitch emotion prefix ("Excited.", "Sad.") | vždy příslovce: „Nadšeně.“, „Smutně.“ (nikdy „Nadšený.“) |
