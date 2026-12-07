# Molaplan ILP, versio B: osaluettelo (BOM) ja hankintapaikat Suomesta

Hinnat sis. ALV 25,5 %, tarkistettu kauppojen sivuilta 7.12.2026 (XIAO-kortti ja antennit tarkistettu samana päivänä). Saatavuus muuttuu: tarkista ennen tilausta.
Kytkentäohje ja turvallisuus: [johdotus.md](johdotus.md).

## Vakio-osat (kaikki merkit)

| Osa | Partco | Hinta | Saatavuus 7.12.2026 | Vaihtoehto |
|---|---|---|---|---|
| **Tasomuunnin** Pololu 2595, kaksisuuntainen, 4 kanavaa (1,7…18 V); levyllä **ei ole GND-nastaa** (LV, L1–L4 / HV, H1–H4), yhteinen maa johdotetaan suoraan | [POLOLU-2595](https://www.partco.fi/tuote/kaksisuuntainen-logiikkatasomuunnin-1-7-18v-10721) | **6,24 €** | Varastossa | SP-Elektroniikka: [kaksisuuntainen logiikkatasomuunnin](https://www.spelektroniikka.fi/p24625-kaksisuuntainen-logiikkatasomuunnin-moduuli-fi.html) 2,50 € |
| **Step-down** LM2596, säädettävä 1,3–35 V 2 A (vain merkit, joiden liitäntä ei anna 5 V:a) | [DSN2596](https://www.partco.fi/tuote/step-down-dc-dc-muunnin-1-3-35v-2a-lm2596-5750) | **7,70 €** | Varastossa | SP-Elektroniikka: [LM2596 1,2–30 V 3 A](https://www.spelektroniikka.fi/p23827-step-down-saadettava-dc-dc-muunnin-konvertteri-12-30v-3a-ic-piirilla-lm2596-fi.html) 4,00 € |
| **Suojadiodi** Schottky SS34 (3 A, 40 V) tai 1N5819 (1 A, 40 V) – 12 V:n syöttöön, väärän napaisuuden suoja | Partco / SP-Elektroniikka (nimike haettava; hintaa ja saatavuutta ei voitu varmentaa automaattisesti) | n. 0,2–0,5 € | – | Mikä tahansa Schottky ≥ 1 A, ≥ 30 V käy |
| **Palautuva sulake** (polyfuse) 0,5–1 A, 16–30 V – 12 V:n syöttöön | Partco / SP-Elektroniikka (nimike haettava; ei varmennettu) | n. 0,3–1 € | – | |
| **ESP32-kortti: Seeed Studio XIAO ESP32-C3** (suositus, pieni; U.FL-antenniliitin) | [XIAO ESP32C3](https://www.partco.fi/tuote/seeed-studio-xiao-esp32c3-357) | 10,74 € | loppu varastosta 7.12.2026 | [XIAO ESP32C3, esijuotetut nastat](https://www.partco.fi/tuote/seeed-studio-xiao-esp32c3-pre-soldered-15190) 13,18 €, tilapäisesti loppu |
| Antenni XIAO ESP32-C3:lle (metallikuorisen sisäyksikön sisällä) | [2.4GHz Rod Antenna for XIAO ESP32C3](https://www.partco.fi/tuote/2-4ghz-rod-antenna-for-xiao-esp32c3-6707) | 6,77 € | loppu varastosta 7.12.2026 | [WiFi-antenni 2,4 GHz U.FL/IPEX 100 mm](https://www.partco.fi/tuote/wifi-antenni-2-4ghz-u-fl-ipex-100mm-2063) 4,14 €, varastossa |
| **ESP32-kortti: klassinen ESP32** (WROOM-32) | [ESP32-UNO (ESP-WROOM-32)](https://www.partco.fi/tuote/arduino-esp32-kehityskortti-esp-wroom-32-2526) 27,29 € – iso; [NodeMCU ESP32](https://www.partco.fi/tuote/nodemcu-esp32-development-board-343) 18,20 € | ks. vas. | ESP32-UNO varastossa (1 kpl); NodeMCU loppu; [Cytron Maker ESP32](https://www.partco.fi/tuote/cytron-maker-esp32-kehityskortti-wifi-ja-bluetooth-yhteydellä-15142) 18,20 € tilaustuote | SP-Elektroniikka: [ESP32 WROOM-32D kehityskortti](https://www.spelektroniikka.fi/p33170-esp32-wroom-32d-kehityskortti-fi.html) 15,90 € |
| Kutistesukka (eristys) | [kutistesukkasarja 100 kpl](https://www.partco.fi/tuote/kutistesukkasarja-100kpl-laatikko-7779) | 10,50 € | Varastossa | – |
| Johdin 0,1–0,25 mm² (AWG 28–24), 5 johdinta, n. 0,5 m | yleistarvike | – | – | – |

> **LM2596 on säädettävä ja tulee usein asetettuna yli 5 V:iin.** Säädä lähtö yleismittarilla **5,0 V:iin
> ennen kuin kytket ESP32:n.** Ks. [johdotus.md](johdotus.md#️-lm2596-jännitteenalennin-säädä-50-v-ennen-esp32n-kytkemistä).

> **Tuetut kortit:** klassinen ESP32 (`molaplan-ilp-esp32*.bin`) ja **Seeed Studio XIAO ESP32-C3**
> (`molaplan-ilp-xiao-c3*.bin`), molemmat testaamatta laitteella. Nastakartta ja kytkennät:
> [johdotus.md](johdotus.md#seeed-studio-xiao-esp32-c3-testaamatta-laitteella). Muut C3-kortit (esim. SP-Elektroniikan
> [ESP32-C3 SuperMini](https://www.spelektroniikka.fi/p29295-esp32-c3-supermini-wifi-bluetooth-kehitysalusta-fi.html)
> 8,90 €) eivät ole tuettuja: niiden nastat ovat erilaiset eikä kortin laiteohjelmistoa ole käännetty niille.
> XIAO ESP32-C3 on ulkoisella 5 V:lla ja USB:llä samanaikaisesti ei käytettävä; ks. johdotus.md.

## Merkkikohtaiset osat

| Merkki | Tarvitaan | Partco | Hinta | Vaihtoehto / huom. |
|---|---|---|---|---|
| Mitsubishi Electric CN105 | JST PAP-05V-S + 5 × SPHD-002T-P0.5; tasomuunnin; **LM2596** (12 V → 5 V) | **ei** (PA-sarjaa ei löydy Partcolta) | – | SP-Elektroniikka: ei löydy. JST PH (2,0 mm) [PHR-5](https://www.partco.fi/tuote/jst-phr-naarasliitin-viidellä-pinnillä-1972) 1,12 € (varastossa) on samalla jaolla, mutta **sopivuutta PA-otsikkoon ei ole varmistettu** eikä se lukitu – käytä vain varmistettuasi ja kiinnitä johto. RS Finland / Kouluelektroniikka: ei voitu tarkistaa |
| Panasonic CN-CNT | PAP-05V-S + SPHD-002T-P0.5; tasomuunnin; **ei LM2596:ta** (5 V) | **ei** | – | kuten yllä |
| Mitsubishi Heavy CNS | JST XHP-5 + SXH-001T-P0.6; tasomuunnin; **LM2596** (12 V) | **kyllä**: [XHP-5 (sis. pinnit)](https://www.partco.fi/tuote/jst-xh-liitin-5-napainen-sis-pinnit-1980) | 1,81 € | Partcolla tilapäisesti loppu 7.12.2026 |
| Midea + rinnakkaismerkit | USB-A-urosliitin; tasomuunnin; **ei LM2596:ta** (USB 5 V) | **kyllä**: [USB A-urosliitin kuorella](https://www.partco.fi/tuote/usb-a-urosliitin-kuorella-15156) | 1,51 € | Partcolla tilapäisesti loppu. SP-Elektroniikka: [USB A uros, vapaat johdonpäät 28–30 cm](https://www.spelektroniikka.fi/p1523-usb-a-uros-vapaat-johdonpaat-pituus-n-28-30-cm-fi.html) 2,50 €, [USB A uros puristettava](https://www.spelektroniikka.fi/p20085-usb-a-uros-liitin-puristettava-ei-tarvitse-juottaa-muovikuori-fi.html) 1,70 € |
| Daikin S21 | JST EHR-5 + SEH-001T-P0.6; tasomuunnin; **LM2596** (VCC > 5 V) | **ei** | – | SP-Elektroniikka: ei löydy. XH-kuori ei sovi EH-otsikkoon |
| Toshiba CN22 | PAP-05V-S + SPHD-002T-P0.5 (vanhat 4-napaiset: Toshiban kaapeli 43T60480); tasomuunnin; **ei LM2596:ta** (5 V) | **ei** | – | kuten Mitsubishi Electric |
| Gree / Sinclair | mallin Wi-Fi-moduulin liitin (vertaa alkuperäiseen); tasomuunnin; **ei LM2596:ta** (5 V) | – | – | liitin vaihtelee mallin mukaan |

### Esimerkkihinnat Partcolta (vakio-osat)

- Mitsubishi Electric / Mitsubishi Heavy / Daikin (tarvitsevat step-downin):
  Pololu 2595 6,24 € + DSN2596 7,70 € = **13,94 €** + ESP32-kortti + liitin.
- Panasonic / Midea / Toshiba / Gree (5 V liitännästä): Pololu 2595 **6,24 €** + ESP32-kortti + liitin.

## Mitä ei voitu tarkistaa

- **RS Finland** (fi.rs-online.com) ja **Kouluelektroniikka** (kouluelektroniikka.fi) estävät automaattisen
  haun (bottitarkistus). Niiden hintoja ja saatavuutta ei ole tässä; tarkista selaimella. JST PA- ja EH-sarjan
  kuoria ja kontakteja kannattaa etsiä niistä tai kansainvälisistä komponenttikaupoista.
- Partcon ja SP-Elektroniikan hakutulokset on tarkistettu 7.12.2026; kaikki tämän sivun linkit avautuivat.
