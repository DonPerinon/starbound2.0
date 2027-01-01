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
X'i, Thelusian, Aen, Fenerox, Vel'uuish, Elder, Precursor, Miniknog, Lunari, Akkimari, Droden,
Protectorate → **Protektorát** (jediná výjimka, zavedené).

Skloňování jmen ras (rozhodnuto 2027-01-01):
- **X'i** je podstatné jméno, nesklonné jako Avali („lid X'i“, „Spojení s X'i“); **X'ian** je
  v EN přídavné jméno: ve větě „x'ianský“ malým (jako apexský), v názvech předmětů zůstává
  „… X'ian“ za podstatným jménem („Štít X'ian“).
- **Glitch** a **Droden** se skloňují jako Apex / Hylotl (Glitchové, Glitchů; Drodeni,
  Drodenů, Drodeny, Drodena); v názvech předmětů „… Droden“ za podstatným jménem zůstává.
- **Akkimari** je nesklonné („ve službách Akkimari“); lámaná řeč Akkimari beze změny.
- **Avian** v množném čísle **Avianové** (jako Floranové; ne „Aviani, Aviáni, Aviané“).
- **Nightar** v množném čísle **Nightaři** (Nightarů, jako Bulhaři; ne „Nightarové“).
- **Floran** v množném čísle **Floranové** (mimo vlastní řeč Floranů, kde „Floran jsou“ zůstává).
- **Peglaci** zní česky jako množné číslo: v textu skloňovat (Peglaců, peglacký), v názvech
  předmětů „… Peglaci“ za podstatným jménem.

FU materiály a prvky: Aegisalt, Ferozium, Violium, Solarium, Durasteel, Zerchesium, Telebrium,
Densinium, Irradium, Xithricite, Penumbrite, Pyreite, Isogen, Aetherium, Aether, Effigium,
Trianglium, Nocxium, Exonite, Erchius, Quietus, Microformer → **Mikroformer**, Terraformer →
**Terraformer**, Mech → **mech** (životné jako robot: gen. mecha, dat. mechovi, mn. č. mechy / mechů; velké M jen na začátku věty či názvu: „Paže mecha“, „Hangár mechů“), Booster → **Booster**, Spawner → **Spawner**.

Přídavné jméno z FU materiálu tvoř příponou -ový/-ová/-ové: aegisaltový, feroziový, violiový,
solariový, durasteelový, zerchesiový, telebriový, densiniový, irradiový, xithricitový,
penumbritový, pyreitový, isogenový, aetheriový, effigiový, triangliový, nocxiový, exonitový,
erchiový, lunarijský, precursorský, elderský, nightarský, skathský.

Rasy jako přídavná jména: apexský, avianský, floranský, glitchský, hylotlský, novakidský,
lidský (Human), avalijský (Avali), protektorátní, x'ianský (X'i), mantizijský (Mantizi),
peglacký (Peglaci), drodenský (Droden), akkimarský (Akkimari).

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
| Sign / Banner / Flag / Statue / Painting / Display / Rack | cedule / prapor / vlajka / socha / obraz / vitrína / stojan | Display = vitrína jen u výstavní skříňky; obrazovka je „displej“ |
| Pot / Jar / Basket / Box / Crate / Barrel / Pod | květináč (rostliny) nebo hrnec / sklenice (sklo) nebo nádoba (hlína, urny) / koš / krabice / bedna / sud / modul (drop pod = výsadkový modul, capture pod = zajímací modul) | ne „chytací modul“, „odchytová kapsle“ |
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
| Fuel / Energy / Power / Juice / Soup / Stew | palivo / energie / energie (power core = energetické jádro) / džus / polévka / guláš | Juice: „džus“ u nápojů i v jejich popisech; „šťáva“ jen mimo nápoje (tekutina, „run out of juice“ = energie) |
| Contract / Schematics / Blueprint / Bundle / Set / Letter | smlouva / plány / schéma / balíček / sada / dopis | Set Bonuses = „Bonusy sady“, ne „set“ |
| Small / Tiny / Medium / Large / Huge | malý / drobný / střední / velký / obrovský | |
| Ornate / Ancient / Dark / Golden / Wooden / Cute / Cosmic | zdobený / starobylý / temný nebo tmavý / zlatý / dřevěný / roztomilý / kosmický | Dark: „tmavý“ pro barvu a odstín, „temný“ pro stín, zlo a Shadow |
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
| Kirhos, Kirhosi, Peglaci, Mantizi, Cat, Xi (jména ras v názvech předmětů) | podstatné jméno + jméno: „Lodní dveře Kirhos“ | Kirhos / Kirhosi podle EN (EN používá oba tvary); ve větě přídavná jména mantizijský, peglacký, x'ianský (viz Nepřekládané termíny) |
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
  - **floranDescription**: Floran mluví o sobě ve třetí osobě a sloveso časuje („Floran chce…“,
    „Floran rád počítá“, ne infinitiv „Floran rád počítat“; rozkazy a exklamace v infinitivu jsou
    v pořádku), syčí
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
| Bee types (Aquarum, Crystalwing, Reaper…) | jméno typu zůstává anglicky i v `shortdescription`: Včela/Trubec/Královna X, Mladá královna X („Královna Artisan“, ne „Řemeslná královna“); výjimka Honey = medová |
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
| Greenfinger(s) / Hunt, Great Hunt / Ring of Thorns (Floran) | zelenoprst(i) (role; postava jménem Greenfinger zůstává „Greenfinger“) / lov, Velký lov / Trnový kruh |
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
| Glitch emotion prefix ("Excited.", "Sad.") | emoce vždy příslovcem: „Nadšeně.“, „Smutně.“ (nikdy „Nadšený.“); Impressed = Ohromeně, Bewildered = Zmateně, Jealous = Žárlivě, Envious = Závistivě, Informed = Informovaně, Intrigued = Zaujatě, výjimka Interested = „Se zájmem.“ |
| Glitch prefix bez emoce (Analysis, Statement, Observation, Identify, Explanation) | podstatné jméno: „Analýza.“, „Konstatování.“, „Pozorování.“, „Identifikace.“, „Vysvětlení.“ (Analyse / Analytical = „Analyticky.“, Observant / Attentive = „Pozorně.“) |
| Watchers (Avikani) / Watcher (FU objekt, logika) | Hlídači / Pozorovatel (dvě různé věci) |
| Seekers (skathská kasta) | Hledači, velké H (jiný kontext než Hledač v Arcaně) |
| Sunborn | Sunborn, gen. Sunborna, mn. č. Sunborni / Sunbornů, 5. pád Sunborne, adj. sunbornský |
| The Lotus (bohyně) / Book of the Lotus | bohyně Lotos (sloveso v ženském rodě) / Kniha Lotosu |
| Rim (okrajové oblasti) / Rimdweller | Okraj / obyvatel Okraje („Schránka z Okraje“, „Bojový oblek z Okraje“) |
| Trink Circuit | Trinkijský okruh (lámaná řeč Akkimari „Okruh-Trink“ beze změny) |
| Letheia Facility / Brine Star / Penguin Highway | Zařízení Letheia / Brine Star / Penguin Highway (beze změny) |
| Captain (oslovení hráče i titul) | kapitán, malým uprostřed věty |
| Esther Bright, paní Bright | bez přechýlení („paní Bright“, ne „Brightová“), skloňovat jen křestní jméno |
| Caketop / Cupcaketop (příšery) | Caketop / Cupcaketop, skloňovat (Caketopů, Cupcaketopové) jako Poptop |
| Toxin Thirds | Třetina Toxinu (příšera Toxin zůstává „Toxin“) |
| Capturenaut (sada) | Capturenaut (vlastní jméno sady) |

## Dohodnuté pojmy po korektuře (závazné)

Rozhodnuto s autorem modu při korektuře dialogů, kodexu a popisů. Platí pro všechny další dávky.

| EN | CS | Poznámka |
|---|---|---|
| HP (health points) | HP | ne „ZP“; „zdraví“ jen v běžné větě |
| Jumpgate / Vehicle Jumpgate | skoková brána / skoková brána pro vozidla | ne „jumpgate“ |
| Airlock | přechodová komora | „Airlock Door/Hatch“ = vzduchotěsné dveře / poklop |
| Vanguard (Skath) | Předvoj (ve větě skloňovat: Předvoje, Předvojem, o Předvoji) | v názvech zbraní zůstává značka „… Vanguard“, i u výstavních zbraní („Výstavní puška Vanguard“) |
| [REDACTED] | [VYMAZÁNO] / [Vymazáno] | |
| Bar (kov) | ingot | „bars“ u dveří/mříží = tyče, „candy bar“ = tyčinka |
| Armor / Chestpiece | zbroj / kyrys | ne „brnění“ |
| Tech(s) | tech / techy | ne „technika/technologie“ |
| Turret | věž | |
| The label reads, … | Na štítku stojí: … | |
| Cooldown | prodleva | |
| Seeker (Arcana) | Hledač | |
| Alien | mimozemšťan | ne „vetřelec“ |
| Tier N | Stupeň N | |
| Infuse / Infusion Station (Elithian) | prosytit / Infuzní stanice | „infused“ = prosycený; ne „nasytit“ |
| Magiwood / Energy Wood | magidřevo, adj. magidřevěný / energetické dřevo (materiál), adj. energodřevěný (názvy) | |
| Galvasteel | galvasteel | jako durasteel, plasteel |
| Lab Notes N | Laboratorní zápisky N | |
| Hive Brood | úlové plémě | malým, není vlastní jméno |
| Mansion (nábytek Arcana) | zámecký … (nábytek), sídlo (volný text) | |
| Essence / Pixels (výzkum) | Esence / Pixely | |
| Cyan | azurový | ne „tyrkysový“ |
| Crit Chance / Crit Damage | v seznamech bonusů „Šance na krit“ / „Krit. poškození“, v souvislém textu „šance na kritický zásah“ / „kritické poškození“ | |
| Shield Bash / Shield (Bash) Push | úder štítem / odhození štítem | ne „náraz, odraz, odtlačení, odstrčení“ |
| Caliginous Gas | temný plyn | |
| Sprouting Table | klíčicí stůl | účelové -icí jako psací stůl |
| Tech Tablet / Tech Console | tablet techů / konzole techů | |
| `<unknown>` (precursorský kodex) | `<neznámé>` | |
| Trim | lišta (kov, dřevo, díly lodi) / lem (látka, výšivka) | |
| Milkshake | koktejl (mléčný koktejl) | |
| Nocxium Stool | stolička (rasové popisy v EN říkají „chair“, proto tam židle) | |
| Bunk / Wall Bunk | palanda / nástěnné lůžko | |
| Design | design (vzhled, styl) / návrh (plán, náčrt) | |
| Caliche | kaliche („Kámen kaliche“, „Mikroformer kaliche“) | kalich je pohár |
| Peanut Butter | arašídové máslo | ne hovorové „burákové“ |
| Příchutě zmrzliny (Avesmingo Swirl, Diadia Chunk) | přeložené (avesmingový vír, diodiové kousky) | |
| Sentient (slime, hive) | vnímající („Vnímající sliz“, „Vnímající úl“) | |
| Respawn chamber | oživovací komora | ne „regenerační“ |
| S.A.I.L. / SAIL | ženský rod (umělá inteligence), nesklonné: „Moje SAIL řekla“, „do své S.A.I.L.“ | |
| Seznamy bonusů a imunit (řádky s odrážkou) | každá položka s velkým písmenem jako v EN („Imunita: Otrava, Proto-jed“) | UI štítky, ne souvislý text |
| Alt-Fire | alternativní střelba, v řádcích statistik „alt. střelba“ | ne „sekundární střelba“, ne „palba“ |
| Insanity / Madness | Nepříčetnost (stavový efekt, imunita) / Šílenství (výzkumná měna, „Nárůst šílenství“) | přídavné jméno insane = šílený; literární texty zůstávají |
| Khe: „mew“ (= já) | nesklonné „mňau“ („pro mňau“) | |
| Sequencer (logické obvody) | sekvencer | genový „sekvenátor“ zůstává |
| Tether | vodítko (mazlíčci: Pet Tether, Multi-Tether = vícenásobné vodítko) / pouto (energie, háky: Energetické pouto) | |
| Keycard | přístupová karta | ne „klíčová karta“ |
| Meatman (řeč Floranů) | masový muž | floranský výraz pro člověka / masové bytosti |
| Weathered | zvětralý | |
| Light Frame (díl mecha) | Lehký rám (N) | ruší hmotnost, ne světlo |
| Augmenty: název | `displayName` = `shortdescription`; „Imunita vůči X“ / „Odolnost proti X“ („Odolnost proti kosmu I“) | |
| Wort / Dark Wort | mladina / tmavá mladina | |
| Electrified (štítek stavu) | Elektrizace | |
| Tech Card | karta techu, mn. č. karty techů | jako tablet techů |
| Hunger Drain | úbytek sytosti | ne „úbytek hladu“ (to je opak) |
| Floran: stab / cut, slash | bodat, bodnout (bojový pokřik „Čas ssspíchat!“) / sekat | sykot nepřidávat do slov bez „s“; „Floranysss / Floranůsss“ se třemi s |
| Officer | důstojník (hodnost) / policista, strážník (policie, oslovení) | |
| Thorn Fruit | trnoplod („Koš trnoplodů“) | viz Plodiny |
| The Daily Peel (apexské noviny) | Denní slupka | |
| Status Pod | stavový modul („Sklad stavových modulů“) | stázový modul = Stasis Pod |
| Foraging Table | sběrný stůl | ne „sběračský“ |
| Burn Resistance Spray | Sprej proti popálení | |
| Blast Door | pancéřové dveře | ne „protiexplozní / ochranné dveře, vrata“ |
| Pathfinder / Stalker, Tracker | Stezkař, stezkař / stopař | |
| Bolter (Trink) | Bolter | |
| Sandcrawler / Sandspitter | písečný lezec / písečný plivač | skloňovat |
| Pet Healer / Pet Healing Station | léčebna mazlíčků / léčebná stanice pro mazlíčky | stroj, ne osoba |
| Scavenger | šrotař (kdo sbírá šrot, i frakce v Arcaně) | „mrchožrout“ jen zvíře nebo nadávka; avikanští „sběrači“ (kostěná zbroj) zůstávají |
| Marauder / Raider | plenitel / nájezdník | |
| Horizon (frakce Arcany) | Horizon, skloňovat (Horizonu, Horizonem), bez „The“ | Event Horizon = horizont událostí; The World Horizon beze změny |
| Timeless (planety) | nadčasový | |

## Plodiny (záväzné)

Jeden názov pre každú plodinu: plod, semienko, jedlá aj popisy. Semienko je vždy „Semínko <genitív>“.

| EN | nominatív | genitív | množné č. | prídavné meno | semienko |
|---|---|---|---|---|---|
| Achvass | achvass | achvassu | achvassy | achvassový | Semínko achvassu |
| Amberplum | jantarovka | jantarovky | jantarovky | jantarovkový | Semínko jantarovky |
| Ambrum | ambrum | ambrumu | ambrumy | ambrumový | Semínko ambrumu |
| Apalite Crystal | krystal apalitu | krystalu apalitu | krystaly apalitu | – | Semínko krystalu apalitu |
| Ardenreef | ardenreef | ardenreefu | ardenreefy | ardenreefový | Semínko ardenreefu |
| Automato | automato | automata | automata | – | Semínko automata |
| Avesmingo | avesmingo | avesminga | avesminga | avesmingový | Semínko avesminga |
| Banana | banán | banánu | banány | banánový | Semínko banánu |
| Basbron | basbron | basbronu | basbrony | basbronový | Semínko basbronu |
| Beakseed | zobákosemeno | zobákosemene | zobákosemena | zobákosemenový | Semínko zobákosemene |
| Beeflower | včelokvět | včelokvětu | včelokvěty | včelokvětový | Semínko včelokvětu |
| Biscorn | biscorn | biscornu | biscorny | biscornový | Semínko biscornu |
| Blex Cactus | kaktus Blex | kaktusu Blex | kaktusy Blex | – | Semínko kaktusu Blex |
| Blizzberry | vánicová bobule | vánicové bobule | vánicové bobule | – | Semínko vánicové bobule |
| Blood Root | krvavý kořen | krvavého kořene | krvavé kořeny | – | Semínko krvavého kořene |
| Bloody Gem | krvavý klenot | krvavého klenotu | krvavé klenoty | – | Semínko krvavého klenotu |
| Blue Melon | modrý meloun | modrého melounu | modré melouny | – | Semínko modrého melounu |
| Bolbohn | bolbohn | bolbohnu | bolbohny | bolbohnový | Semínko bolbohnu |
| Boltbulb | bleskocibule | bleskocibule | bleskocibule | bleskocibulový | Semínko bleskocibule |
| Boneboo | kostibambus | kostibambusu | kostibambusy | kostibambusový | Semínko kostibambusu |
| Borato | borato | borata | borata | boratový | Semínko borata |
| Bracken Tree | strom Bracken | stromu Bracken | stromy Bracken | – | Semínko stromu Bracken |
| Capriole | capriole | capriole | capriole | – | Semínko capriole |
| Carrot | mrkev | mrkve | mrkve | mrkvový | Semínko mrkve |
| Cellpod | buňolusk | buňolusku | buňolusky | buňoluskový | Semínko buňolusku |
| Cerulean Roll | blankytný závin | blankytného závinu | blankytné závity | – | Semínko blankytného závinu |
| Chilli | chilli | chilli | chilli | – | Semínko chilli |
| Cinnamon | skořice | skořice | – | skořicový | Semínko skořice |
| Cocoa | kakao | kakaa | – | kakaový | Semínko kakaa |
| Coffee | káva | kávy | – | kávový | Semínko kávy |
| Coralcreep | korálovec | korálovce | korálovce | korálovcový | Semínko korálovce |
| Corn | kukuřice | kukuřice | – | kukuřičný | Semínko kukuřice |
| Cotton | bavlna | bavlny | – | bavlněný | Semínko bavlny |
| Crystal Plant | krystalová rostlina | krystalové rostliny | krystalové rostliny | – | Semínko krystalové rostliny |
| Currentcorn | proudová kukuřice | proudové kukuřice | – | – | Semínko proudové kukuřice |
| Diodia | diodie | diodie | diodie | diodiový | Semínko diodie |
| Diodia Hybrid | hybridní diodie | hybridní diodie | hybridní diodie | – | Semínko hybridní diodie |
| Dirturchin | hlíňák | hlíňáku | hlíňáky | hlíňákový | Semínko hlíňáku |
| Dunestalk | dunostéblo | dunostébla | dunostébla | dunostéblový | Semínko dunostébla |
| Duskiline Crystal | krystal Duskiline | krystalu Duskiline | krystaly Duskiline | – | Semínko krystalu Duskiline |
| Eggshoot | vejcový výhon | vejcového výhonu | vejcové výhony | – | Semínko vejcového výhonu |
| Eisilshroom | eisilhouba | eisilhouby | eisilhouby | eisilhoubový | Semínko eisilhouby |
| Emera Crystal | krystal Emera | krystalu Emera | krystaly Emera | – | Semínko krystalu Emera |
| Energiflower | energokvět | energokvětu | energokvěty | energokvětový | Semínko energokvětu |
| Erithian Algae | erithiánská řasa | erithiánské řasy | erithiánské řasy | – | Semínko erithiánské řasy |
| Exonite Crystal | krystal exonitu | krystalu exonitu | krystaly exonitu | exonitový | Semínko krystalu exonitu |
| Feathercrown | pérokorunka | pérokorunky | pérokorunky | pérokorunkový | Semínko pérokorunky |
| Feya Crystal | krystal Feya | krystalu Feya | krystaly Feya | – | Semínko krystalu Feya |
| Floralyt | floralyt | floralytu | floralyty | floralytový | Semínko floralytu |
| Flowery Grass | kvetoucí tráva | kvetoucí trávy | kvetoucí trávy | – | Semínko kvetoucí trávy |
| Fluxroot | fluxkořen | fluxkořene | fluxkořeny | fluxkořenový | Semínko fluxkořene |
| Gazelemon | gazelocitron | gazelocitronu | gazelocitrony | gazelocitronový | Semínko gazelocitronu |
| Gemglow | gemglow | gemglowu | gemglowy | gemglowový | Semínko gemglowu |
| Genesiberry | genezní bobule | genezní bobule | genezní bobule | – | Semínko genezní bobule |
| Golden Root | zlatý kořen | zlatého kořene | zlaté kořeny | – | Semínko zlatého kořene |
| Golden Sea Sponge | zlatá mořská houba | zlaté mořské houby | zlaté mořské houby | – | Semínko zlaté mořské houby |
| Goldenglow | goldenglow | goldenglowu | goldenglowy | goldenglowový | Semínko goldenglowu |
| Grape | hrozen | hroznu | hrozny | hroznový | Semínko hroznu |
| Grass | tráva | trávy | trávy | travní | Semínko trávy |
| Greenleaf | zelenolist | zelenolistu | zelenolisty | zelenolistový | Semínko zelenolistu |
| Gurn Onion | cibule Gurn | cibule Gurn | cibule Gurn | – | Semínko cibule Gurn |
| Haleflower | zdravokvět | zdravokvětu | zdravokvěty | zdravokvětový | Semínko zdravokvětu |
| Heartroot | srdcokořen | srdcokořene | srdcokořeny | srdcokořenový | Semínko srdcokořene |
| Hellfire Plant | pekelná rostlina | pekelné rostliny | pekelné rostliny | – | Semínko pekelné rostliny |
| Hops | chmel | chmelu | – | chmelový | Semínko chmelu |
| Ighant | ighant | ighantu | ighanty | ighantový | Semínko ighantu |
| Ignus Chili | chilli Ignus | chilli Ignus | chilli Ignus | – | Semínko chilli Ignus |
| Ita Flower | květ Ita | květu Ita | květy Ita | – | Semínko květu Ita |
| Jilly Root | kořen Jilly | kořene Jilly | kořeny Jilly | – | Semínko kořene Jilly |
| Jungle Mango | džunglové mango | džunglového manga | džunglová manga | – | Semínko džunglového manga |
| Kadavan Cactus | kadavanský kaktus | kadavanského kaktusu | kadavanské kaktusy | – | Semínko kadavanského kaktusu |
| Kadavan Spice | kadavanské koření | kadavanského koření | – | – | Semínko kadavanského koření |
| Kamaran Pod | lusk Kamaran | lusku Kamaran | lusky Kamaran | – | Semínko lusku Kamaran |
| Kiwi | kiwi | kiwi | kiwi | – | Semínko kiwi |
| Lasher | bičovník | bičovníku | bičovníky | bičovníkový | Semínko bičovníku |
| Leafshell | listoskořápka | listoskořápky | listoskořápky | listoskořápkový | Semínko listoskořápky |
| Little Good Berry | malá dobrá bobule | malé dobré bobule | malé dobré bobule | – | Semínko malé dobré bobule |
| Loftgrain | loftgrain | loftgrainu | loftgrainy | loftgrainový | Semínko loftgrainu |
| Lumivine | lumiliána | lumiliány | lumiliány | lumiliánový | Semínko lumiliány |
| Lunar Clematis | lunární plamének | lunárního plaménku | lunární plaménky | – | Semínko lunárního plaménku |
| Mellowroot | jemnokořen | jemnokořene | jemnokořeny | jemnokořenový | Semínko jemnokořene |
| Melodistar | melodihvězda | melodihvězdy | melodihvězdy | melodihvězdový | Semínko melodihvězdy |
| Minkocoa | minkokakao | minkokakaa | – | minkokakaový | Semínko minkokakaa |
| Mireurchin | bahňák | bahňáku | bahňáky | bahňákový | Semínko bahňáku |
| Mushroom | houba | houby | houby | houbový | Semínko houby |
| Nailery | nailery | nailery | – | – | Semínko nailery |
| Neonmelon | neonový meloun | neonového melounu | neonové melouny | – | Semínko neonového melounu |
| Neuropod | neurolusk | neurolusku | neurolusky | neuroluskový | Semínko neurolusku |
| Nightmist Flower | květ noční mlhy | květu noční mlhy | květy noční mlhy | – | Semínko květu noční mlhy |
| Niss | niss | nissu | nissy | nissový | Semínko nissu |
| Oceanite Crystal | krystal oceanitu | krystalu oceanitu | krystaly oceanitu | oceanitový | Semínko krystalu oceanitu |
| Oculemon | okulemon | okulemonu | okulemony | okulemonový | Semínko okulemonu |
| Oonforta | oonforta | oonforty | oonforty | oonfortový | Semínko oonforty |
| Paradise Daisy | rajská sedmikráska | rajské sedmikrásky | rajské sedmikrásky | – | Semínko rajské sedmikrásky |
| Pearlpea | perlohrách | perlohrachu | perlohrachy | perlohrachový | Semínko perlohrachu |
| Pekkit | pekkit | pekkitu | pekkity | pekkitový | Semínko pekkitu |
| Phasefruit | fázový plod | fázového plodu | fázové plody | – | Semínko fázového plodu |
| Phosite Crystal | krystal phositu | krystalu phositu | krystaly phositu | phositový | Semínko krystalu phositu |
| Pineapple | ananas | ananasu | ananasy | ananasový | Semínko ananasu |
| Pinkloom | růžokvět | růžokvětu | růžokvěty | růžokvětový | Semínko růžokvětu |
| Plasmango | plazmango | plazmanga | plazmanga | plazmangový | Semínko plazmanga |
| Potato | brambor | bramboru | brambory | bramborový | Semínko bramboru |
| Pussplum | kočičí švestka | kočičí švestky | kočičí švestky | – | Semínko kočičí švestky |
| Rad Grass | radiační tráva | radiační trávy | radiační trávy | – | Semínko radiační trávy |
| Rasiline Crystal | krystal Rasiline | krystalu Rasiline | krystaly Rasiline | – | Semínko krystalu Rasiline |
| Reed | rákos | rákosu | rákosy | rákosový | Semínko rákosu |
| Reefpod | útesový lusk | útesového lusku | útesové lusky | – | Semínko útesového lusku |
| Rice | rýže | rýže | – | rýžový | Semínko rýže |
| Rockroot | skalokořen | skalokořene | skalokořeny | skalokořenový | Semínko skalokořene |
| Rukar Crystal | krystal Rukar | krystalu Rukar | krystaly Rukar | – | Semínko krystalu Rukar |
| Sagrassa Crystal | krystal Sagrassa | krystalu Sagrassa | krystaly Sagrassa | – | Semínko krystalu Sagrassa |
| Sahkite Crystal | krystal sahkitu | krystalu sahkitu | krystaly sahkitu | sahkitový | Semínko krystalu sahkitu |
| Seaberry | mořská bobule | mořské bobule | mořské bobule | – | Semínko mořské bobule |
| Selvas | selvas | selvasu | selvasy | selvasový | Semínko selvasu |
| Shadowroot | stínokořen | stínokořene | stínokořeny | stínokořenový | Semínko stínokořene |
| Shellfruit | mušloplod | mušloplodu | mušloplody | mušloplodový | Semínko mušloplodu |
| Silverleaf | stříbrolist | stříbrolistu | stříbrolisty | stříbrolistový | Semínko stříbrolistu |
| Slime | sliz | slizu | – | slizový | Semínko slizu |
| Snowberry | sněžná bobule | sněžné bobule | sněžné bobule | – | Semínko sněžné bobule |
| Soaked Wheat | namočená pšenice | namočené pšenice | – | – | Semínko namočené pšenice |
| Solusberry | solusová bobule | solusové bobule | solusové bobule | – | Semínko solusové bobule |
| Soulleaf | dušolist | dušolistu | dušolisty | dušolistový | Semínko dušolistu |
| Springvault | springvault | springvaultu | springvaulty | springvaultový | Semínko springvaultu |
| Sprouted Wheat | naklíčená pšenice | naklíčené pšenice | – | – | Semínko naklíčené pšenice |
| Star Mint | hvězdná máta | hvězdné máty | – | – | Semínko hvězdné máty |
| Strangler Vine | škrtící liána | škrtící liány | škrtící liány | – | Semínko škrtící liány |
| Sugarcane | cukrová třtina | cukrové třtiny | – | – | Semínko cukrové třtiny |
| Sweetscoop | sweetscoop | sweetscoopu | sweetscoopy | sweetscoopový | Semínko sweetscoopu |
| Talon | pazour | pazouru | pazoury | pazourový | Semínko pazouru |
| Tatalot | tatalot | tatalotu | tataloty | tatalotový | Semínko tatalotu |
| Tea Plant | čajovník | čajovníku | čajovníky | čajovníkový | Semínko čajovníku |
| Teratomato | teratomato | teratomata | teratomata | – | Semínko teratomata |
| Thanatite Crystal | krystal thanatitu | krystalu thanatitu | krystaly thanatitu | thanatitový | Semínko krystalu thanatitu |
| Thorn Fruit | trnoplod | trnoplodu | trnoplody | trnoplodový | Semínko trnoplodu |
| Thornitox | thornitox | thornitoxu | thornitoxy | thornitoxový | Semínko thornitoxu |
| Tidenut | mořský ořech | mořského ořechu | mořské ořechy | – | Semínko mořského ořechu |
| Tokanite Crystal | krystal tokanitu | krystalu tokanitu | krystaly tokanitu | tokanitový | Semínko krystalu tokanitu |
| Tomato | rajče | rajčete | rajčata | rajčatový | Semínko rajčete |
| Toxictop | jedovatý vršek | jedovatého vršku | jedovaté vršky | – | Semínko jedovatého vršku |
| Umbral Root | umbrální kořen | umbrálního kořene | umbrální kořeny | – | Semínko umbrálního kořene |
| Uri | uri | uri | – | – | Semínko uri |
| Vahlberry | vahlová bobule | vahlové bobule | vahlové bobule | – | Semínko vahlové bobule |
| Valval | valval | valvalu | valvaly | valvalový | Semínko valvalu |
| Vanus Flower | květ Vanus | květu Vanus | květy Vanus | – | Semínko květu Vanus |
| Vextongue | vexjazyk | vexjazyku | vexjazyky | vexjazykový | Semínko vexjazyku |
| Victor Leaf | list Victor | listu Victor | listy Victor | – | Semínko listu Victor |
| Violiroot | violikořen | violikořene | violikořeny | violikořenový | Semínko violikořene |
| Virusac | virusac | virusacu | virusacy | virusacový | Semínko virusacu |
| Vorit | vorit | voritu | vority | voritový | Semínko voritu |
| Vrelli | vrelli | vrelli | – | – | Semínko vrelli |
| Wartweed | bradavičnice | bradavičnice | bradavičnice | bradavičnicový | Semínko bradavičnice |
| Wheat | pšenice | pšenice | – | pšeničný | Semínko pšenice |
| Wild Praire | divoká prérie | divoké prérie | – | – | Semínko divoké prérie |
| Windflower | větrnice | větrnice | větrnice | větrnicový | Semínko větrnice |
| Wintercorn | zimní kukuřice | zimní kukuřice | – | – | Semínko zimní kukuřice |
| Wretchel | wretchel | wretchelu | wretchely | wretchelový | Semínko wretchelu |
| Wubstem | wubstem | wubstemu | wubstemy | wubstemový | Semínko wubstemu |
| Xax | xax | xaxu | xaxy | xaxový | Semínko xaxu |
| Zathi | zathi | zathi | – | – | Semínko zathi |
