# Molaplan ILP, versio B: johdotus sisäyksikön huolto- / Wi-Fi-liitäntään

Versio B ei käytä IR-lähetintä. Se liitetään sisäyksikön huolto- tai Wi-Fi-moduuliliitäntään ja lukee
lämpöpumpun todellisen tilan: asetuslämpötila, huonelämpö (sisäyksikön anturi), tila, puhallin, lamellit,
ulkolämpötila ja kompressorin tieto (jos merkki kertoo ne) sekä sisäyksikön vikakoodit.

> **Tila: testaamatta laitteella** (myös XIAO ESP32-C3 -tuki). Protokollat perustuvat avoimen lähdekoodin toteutuksiin (ks. lopusta) ja
> niiden tallennettuihin kehyksiin. Liitäntöjen nastajärjestys vaihtelee malleittain: **mittaa aina ennen kytkemistä.**

## ⚠️ Turvallisuus – lue ensin

- **Sisäyksikössä on verkkojännite (230 V).** Kytke lämpöpumppu jännitteettömäksi **pääkytkimestä tai
  sulakkeesta** ennen kuin avaat kannen. Pelkkä kaukosäätimen "pois" ei riitä.
- Odota muutama minuutti ennen kuin kosket piirilevyyn (kondensaattorit).
- Älä kytke mitään verkkojännitteiseen osaan. Liitä vain tässä ohjeessa mainittuun matalajänniteliitäntään.
- Kiinnitä johto ja laite niin, ettei mikään hankaa, kuumene tai jää puhaltimen tai lamellien väliin.
- Laitteen asennus voi vaikuttaa lämpöpumpun takuuseen. Jos et ole varma, käytä ammattilaista.
- Asennat laitteen omalla vastuullasi.

## ⚠️ LM2596-jännitteenalennin: säädä 5,0 V ennen ESP32:n kytkemistä

Vakio-osaluettelon step-down-moduuli (LM2596, esim. Partco DSN2596) on **säädettävä**, ja se toimitetaan usein
asetettuna **yli 5 V:n** jännitteelle. Liian suuri jännite rikkoo ESP32:n heti.

1. Kytke moduulin tuloon (IN+ / IN−) 12 V (sisäyksikön 12 V tai erillinen 12 V:n virtalähde pöydällä).
2. Mittaa yleismittarilla lähtö (OUT+ / OUT−).
3. Kierrä trimmeriä, kunnes lähtö on **5,0 V** (4,9–5,1 V).
4. Vasta sitten kytke lähtö ESP32-kortin **5V / VIN** -nastaan (ei 3V3-nastaan). GND yhteiseksi.
5. Tarkista jännite vielä kerran, kun ESP32 on kytketty.

Merkit, joiden liitäntä antaa itse 5 V:n, eivät tarvitse step-down-moduulia (taulukko alla).

## ⚠️ Mittaa napaisuus ensin – älä luota johdon väriin

Eri valmistajien ja eri sukupolvien liittimissä johtojen värit ja nastajärjestys vaihtelevat, eikä sama väri
tarkoita samaa napaa. **Väärin päin kytketty syöttö (12 V ja maa vaihdettu) rikkoo step-down-moduulin tai ESP32:n.**

1. Mittaa liittimestä yleismittarilla ennen kuin liität mitään: musta mittapiikki maahan (GND-nasta), punainen
   syöttönastaan. Näytön pitää olla **positiivinen** (esim. +12 V). Jos se on negatiivinen, nastat ovat toisin päin.
2. Mitsubishi Heavy CNS: nasta 1 = 12 V (→ step-downin IN+), nasta 5 = GND. Muiden merkkien nastat: ks. merkkikohtainen osio.
3. Kytke ensin vain step-down-moduuli ja mittaa sen lähtö (5,0 V, ks. yllä). Liitä ESP32 vasta sen jälkeen.
4. Suositus: lisää 12 V:n syöttöön **suojadiodi** (Schottky SS34 tai 1N5819, katodi kohti step-downia) ja
   **palautuva sulake** (polyfuse, esim. 0,5–1 A). Diodi estää väärän napaisuuden, sulake rajoittaa oikosulkuvirran.
   Diodi pudottaa jännitettä noin 0,3–0,5 V; LM2596:n tulo sietää sen.

### Jos kytkit napaisuuden väärin

- Irrota syöttö heti. Älä kytke uudelleen ennen kuin napaisuus on mitattu.
- Tunnustele varovasti (virrat irrotettuna): onko LM2596 tai ESP32 kuuma tai haiseeko palaneelta? Jos on, vaihda osa.
- Jos laite ei enää käynnisty, mittaa step-downin lähtö erikseen irrotettuna: 5,0 V = moduuli ehjä, vika on ESP32:ssa
  tai tasomuuntimessa. Tasomuunnin kestää väärän napaisuuden huonosti – vaihda myös se, jos laite ei toimi.
- Liitännän sisäyksikön puoli on yleensä suojattu, mutta jos sisäyksikkö ei käynnisty, älä yritä korjata sitä itse:
  ota yhteys huoltoon.

## Yleinen kytkentä

```
 Sisäyksikön liitäntä            Molaplan ILP (versio B)
 ───────────────────            ─────────────────────────────────────────────────
 12 V (tai VCC) ──► LM2596 (säädetty 5,0 V) ──► ESP32 5V/VIN       (vain jos liitäntä ei anna 5 V:a)
 5 V  ──────────────────────────────────────► ESP32 5V/VIN  ja  tasomuuntimen HV
 GND  ──────────────────────────────────────► ESP32 GND (suoraan, yhteinen maa)
 RX (5 V) ◄── tasomuunnin H1 ── L1 ◄── ESP32 TX
 TX (5 V) ──► tasomuunnin H2 ── L2 ──► ESP32 RX
                tasomuuntimen LV = ESP32 3V3, HV = 5 V
```

### Tasomuunnin Pololu 2595 – ei maanastaa

Pololu 2595 (4 kanavaa, kaksisuuntainen, MOSFET-pohjainen) on pieni levy, jossa on **viisi nastaa kummallakin
reunalla**:

```
   LV-puoli (3,3 V, ESP32)       HV-puoli (5 V, lämpöpumppu)
   ┌────┬────┬────┬────┬────┐    ┌────┬────┬────┬────┬────┐
   │ LV │ L1 │ L2 │ L3 │ L4 │    │ HV │ H1 │ H2 │ H3 │ H4 │
   └────┴────┴────┴────┴────┘    └────┴────┴────┴────┴────┘
```

- **Levyllä ei ole GND-nastaa.** Piiri ei tarvitse maata itse, vaan lähtö- ja tulopuolen jännitteet tulevat
  LV- ja HV-nastoista. Siksi **ESP32:n GND on kytkettävä suoraan lämpöpumpun liittimen GND:hen** (yhteinen maa);
  ilman sitä signaalit eivät toimi. Levyn nastoja ei käytetä maan jatkamiseen.
- **LV** → ESP32:n **3V3**, **HV** → **5 V** (liitännän 5 V tai LM2596:n 5,0 V lähtö). HV:n on oltava korkeampi kuin LV.
- UART-merkit: **H1 ↔ L1** = ESP32 TX → yksikön RX; **H2 ↔ L2** = yksikön TX → ESP32 RX.
- Mitsubishi Heavy (SPI): H1 ↔ L1 = SCK, H2 ↔ L2 = MOSI (molemmat yksiköltä ESP32:lle), H3 ↔ L3 = MISO (ESP32:lta yksikölle).
- Levyn 10 kΩ:n vetovastukset pitävät linjat ylhäällä tyhjäkäynnillä (sopii UART:lle ja SPI:lle).

### Yleistä

- Tasomuunnin tarvitaan kaikille merkeille: ESP32:n nastat eivät kestä 5 V:a.
- Klassisen ESP32:n oletusnastat: UART RX = GPIO16, TX = GPIO17; Mitsubishi Heavy (SPI): SCK = GPIO18,
  MOSI = GPIO19, MISO = GPIO23. XIAO ESP32-C3:n nastat ovat omassa osiossaan alla. Nastat voi vaihtaa
  `config`-komennolla (`"pins":{"rx":..,"tx":..}`); laite hyväksyy vain kyseisen kortin vapaat GPIO-nastat
  (ei flash-, USB- tai käynnistysnastoja).
- Merkki / protokolla valitaan sovelluksessa: laitteen näkymä › Edistyneet › Laitteen versio = Johdotettu,
  sitten Sisäyksikön liitäntä (merkki). Tehtaalla: `provision.py --variant wired --brand <id>`.
- Jos yhteyttä ei tule 30 sekunnissa, sovellus näyttää vian "Ei yhteyttä sisäyksikköön". Tarkista silloin
  TX/RX-suunta (vaihda päittäin), maa ja merkki.

## Tuetut kortit

| Kortti | Firmware / artefakti | Tila |
|---|---|---|
| Klassinen ESP32 (WROOM-32-kehityskortti) | `molaplan-ilp-esp32*.bin` | testaamatta laitteella |
| **Seeed Studio XIAO ESP32-C3** | `molaplan-ilp-xiao-c3*.bin` | testaamatta laitteella |

Kortin laiteohjelmisto on aina oma tiedostonsa: päivitys (OTA) tarkistaa, että allekirjoitettu päivitys on
laitteen omalle kortille, eikä klassisen ESP32:n kuvaa voi asentaa C3:lle tai päinvastoin.

## Seeed Studio XIAO ESP32-C3 (testaamatta laitteella)

Pieni (21 × 17,8 mm) RISC-V-kortti: yksi ydin, USB-C, Wi-Fi + Bluetooth, **U.FL-antenniliitin**, BOOT- ja
RESET-painikkeet. Konsoli on USB-CDC (`Serial` näkyy USB-C:n kautta).

> **Antenni:** jos laite asennetaan metallikuorisen sisäyksikön sisään, kiinnitä kortin U.FL-liittimeen ulkoinen
> antenni (XIAO ESP32-C3 -kortin mukana tulee ulkoinen antenni) ja vie antenni metallikuoren ulkopuolelle. Kortin oma
> piirilevyantenni ei toimi metallikotelon sisällä.

### Nastakartta

| Silkkipainatus | GPIO | Käyttö tässä laitteessa | Huom. |
|---|---|---|---|
| D0 | GPIO2 | – | käynnistysnasta, ei käytetä |
| D1 | GPIO3 | **MHI SCK** (versio B, Mitsubishi Heavy) | tulo |
| D2 | GPIO4 | **MHI MOSI** (versio B, Mitsubishi Heavy) | tulo |
| D3 | GPIO5 | **MHI MISO** (versio B, Mitsubishi Heavy) | lähtö |
| D4 | GPIO6 | **SHT3x SDA** tai **DS18B20 data** (versio A) | DS18B20: 4,7 kΩ vetovastus 3V3:een; I²C yritetään ensin |
| D5 | GPIO7 | **SHT3x SCL** (versio A) | |
| D6 | GPIO21 | **UART1 TX** → lämpöpumppu (versio B) | ks. huomio alla |
| D7 | GPIO20 | **UART1 RX** ← lämpöpumppu (versio B) | |
| D8 | GPIO8 | – | käynnistysnasta, ei käytetä |
| D9 | GPIO9 | **BOOT-painike**: 3–9 s = Wi-Fi-asetustila, ≥ 10 s = tehdasasetukset | käynnistysnasta; ei saa olla vedettynä alas virran kytkennässä |
| D10 | GPIO10 | **IR-lähetin** (versio A) | IR-LED transistorin kautta |
| 3V3 | – | **tasomuuntimen LV** | |
| 5V | – | virran sisääntulo: LM2596:n 5,0 V tai liitännän 5 V; tasomuuntimen HV | |
| GND | – | yhteinen maa (suoraan liittimen GND:hen) | |

- Kortissa ei ole käyttäjän LED-valoa, joten tilan merkkivaloa ei ole.
- GPIO12–17 ovat flash-muistin ja GPIO18/19 USB:n nastoja (ei ulos). GPIO2/8/9 ovat käynnistysnastoja (strapping).
- **UART1 D6/D7 (GPIO21/20)** ovat samalla ESP32-C3:n käynnistyslokin nastat: kortti voi lähettää virran kytkennässä
  lyhyen sarjatulosteen TX-nastaan (D6). Kehykset ovat tarkistussummallisia, joten sisäyksikkö hylkää ne, mutta
  jos jokin yksikkö käyttäytyy oudosti käynnistyksessä, siirrä UART toisille nastoille
  (`{"cmd":"config","pins":{"rx":6,"tx":7}}`, jolloin SHT3x/DS18B20 ei ole käytössä).
- IR-lähetin (D10) ja anturi (D4/D5) sekä protokollanastat (D1–D3, D6/D7) ovat kaikki eri nastoilla, joten sama
  laiteohjelmisto toimii molemmissa versioissa.
- Virta: kytke ulkoinen 5 V **5V**-nastaan ja GND **GND**-nastaan. **Älä kytke USB:tä ja ulkoista 5 V:a yhtä aikaa**:
  ohjelmoi USB:llä, kun sisäyksikön virta on pois ja 5 V -johto irti.
- Mitsubishi Heavy (CNS): SPI-väylä luetaan ohjelmallisesti (CNS:ssä ei ole chip select -linjaa, joten ESP32:n
  laitteisto-SPI-slave ei sovellu: ei C3:lla eikä klassisella ESP32:lla). C3:ssa on vain yksi ydin, joten
  Wi-Fi-liikenne voi harvoin pudottaa kehyksen; ajuri ohittaa virheelliset kehykset ja jatkaa (kehyksiä tulee noin
  40 ms:n välein). Sama ohjelmallinen menetelmä toimii yhden ytimen ESP8266:lla MHI-AC-Ctrl-projektissa, ja
  C3:n SPI-tehtävä on Wi-Fi-tehtäviä alempana mutta Arduinon pääsilmukkaa korkeammalla prioriteetilla.
  **Testaamatta laitteella.**
- Ensimmäinen ohjelmointi USB:llä: `provision.py --board xiao-c3 --flash molaplan-ilp-xiao-c3-factory.bin`
  (ks. [tehdasohje.md](tehdasohje.md)). Jos kortti ei vastaa, pidä BOOT painettuna, paina RESET ja vapauta BOOT.

### Kytkentä merkeittäin (XIAO ESP32-C3)

Yhteistä: **XIAO 3V3 → shifterin LV**, **5 V (LM2596 tai liitännän 5 V) → XIAO 5V ja shifterin HV**,
**XIAO GND → liittimen GND (suoraan)**. Shifterillä ei ole GND-nastaa.

| Merkki | XIAO TX (D6) → L1/H1 → yksikön RX | Yksikön TX → H2/L2 → XIAO RX (D7) | 5 V XIAO:lle |
|---|---|---|---|
| Mitsubishi Electric CN105 | D6 (GPIO21) → L1 → H1 → nasta 5 (RX) | nasta 4 (TX) → H2 → L2 → D7 (GPIO20) | LM2596 (nasta 1 = 12 V → 5,0 V) |
| Panasonic CN-CNT | D6 → L1 → H1 → nasta 3 | nasta 2 → H2 → L2 → D7 | liittimen 5 V (nasta 1), ei step-downia |
| Midea (USB-A) | D6 → L1 → H1 → D−/D+ (toinen) | D−/D+ (toinen) → H2 → L2 → D7; jos ei vastausta, vaihda suunta | USB-A VBUS 5 V, ei step-downia |
| Daikin S21 | D6 → L1 → H1 → nasta 3 | nasta 2 → H2 → L2 → D7 | LM2596 (nasta 4 VCC → 5,0 V) |
| Toshiba CN22 | D6 → L1 → H1 → nasta 4 | nasta 1 → H2 → L2 → D7 | liittimen 5 V (nasta 3), ei step-downia |
| Gree / Sinclair | D6 → L1 → H1 → yksikön RX (mittaa) | yksikön TX → H2 → L2 → D7 | liittimen 5 V, ei step-downia |
| Mitsubishi Heavy CNS (SPI) | – | SCK (nasta 2) → H1 → L1 → **D1** (GPIO3); MOSI (nasta 3) → H2 → L2 → **D2** (GPIO4); MISO (nasta 4) ← H3 ← L3 ← **D3** (GPIO5) | LM2596 (nasta 1 = 12 V → 5,0 V) |

### Kytkentäkuvat (XIAO ESP32-C3)

**Mitsubishi Heavy (CNS) – XIAO ESP32-C3** (ensimmäinen testattava merkki; kytkentä vastaa laiteohjelmiston nastakarttaa):

![Mitsubishi Heavy CNS – XIAO ESP32-C3: CNS 1 12 V → step-down, 5 = GND, 2 SCK → H1/L1 → D1, 3 MOSI → H2/L2 → D2, 4 MISO ← H3/L3 ← D3](kytkenta_mhi_cns_xiao.png)

- CNS 1 (12 V) → step-down IN+; CNS 5 (GND) → step-down IN− ja XIAO GND (yhteinen maa; LM2596-moduulin IN− ja
  OUT− ovat sama maa).
- Step-down OUT+ (**säädetty 5,0 V:iin ennen kytkentää**) → XIAO 5V ja tasomuuntimen HV; XIAO 3V3 → tasomuuntimen LV.
- CNS 2 SCK → H1/L1 → D1 (GPIO3); CNS 3 MOSI → H2/L2 → D2 (GPIO4); CNS 4 MISO → H3/L3 → D3 (GPIO5).
- Mittaa 12 V CNS-liittimen nastojen 1 ja 5 välillä ennen kytkemistä.

**Mitsubishi Electric (CN105) – XIAO ESP32-C3** (muut UART-merkit kytketään samoin: D6 = TX → L1/H1, D7 = RX ← L2/H2):

![Mitsubishi Electric CN105 – XIAO ESP32-C3: CN105 1 12 V → step-down, 2 GND, 4 TX → H2/L2 → D7, 5 RX ← H1/L1 ← D6, nasta 3 tyhjäksi](kytkenta_cn105_xiao.png)

- CN105 nasta 1 (12 V) → step-down IN+; nasta 2 (GND) → step-down IN− ja XIAO GND; nasta 3 (5 V) jää tyhjäksi.
- Step-down OUT+ (5,0 V) → XIAO 5V ja tasomuuntimen HV; XIAO 3V3 → tasomuuntimen LV.
- CN105 nasta 4 (TX) → H2/L2 → D7 (GPIO20); nasta 5 (RX) ← H1/L1 ← D6 (GPIO21).

Liittimien nastajärjestys, liitinkuoret ja kontaktit ovat merkkikohtaisissa osioissa alla.

## Yhteenveto merkeittäin

| Merkki (driver-id) | Liitäntä sisäyksikössä | Liitinkuori + kontaktit | Signaalit | Virta laitteelle | Step-down? | Varmuus |
|---|---|---|---|---|---|---|
| Mitsubishi Electric (`mitsubishi_cn105`) | CN105 | JST **PAP-05V-S** + **SPHD-002T-P0.5** (tai -001T-P0.5) | UART 2400 8E1, 5 V | nasta 1 = 12 V | **kyllä** (12 V → 5 V) | korkea |
| Panasonic (`panasonic_cnt`) | CN-CNT | JST **PAP-05V-S** + **SPHD-002T-P0.5** | UART 9600 8E1, 5 V | 5 V liitännässä | ei (5 V) | keskitaso |
| Mitsubishi Heavy (`mhi_spi`) | CNS | JST **XHP-5** + **SXH-001T-P0.6** | SPI (yksikkö on master), 5 V | 12 V | **kyllä** | keskitaso |
| Midea + rinnakkaismerkit (`midea`) | USB-A-naaras (Wi-Fi-moduulin paikka) | **USB-A-urosliitin** | UART 9600 8N1, 5 V (D−/D+) | 5 V (USB VBUS) | ei (5 V) | keskitaso |
| Daikin (`daikin_s21`) | S21 | JST **EHR-5** + **SEH-001T-P0.6** | UART 2400 8E2, 5 V | VCC > 5 V | **kyllä** | keskitaso |
| Toshiba (`toshiba`) | CN22 | JST **PAP-05V-S** + **SPHD-002T-P0.5** (vanhat 4-napaiset: kaapeli 43T60480) | UART 9600 8E1, 5 V | +5 V liitännässä | ei (5 V) | matala |
| Gree / Sinclair (`gree`) | Wi-Fi-moduulin 4-napainen liitin | mallin mukaan (mittaa / vertaa alkuperäiseen moduuliin) | UART 4800 8E1, 5 V | +5 V liitännässä | ei (5 V) | matala |

"Varmuus" = kuinka hyvin protokolla on dokumentoitu ja testattu avoimissa projekteissa; mikään niistä ei ole
vielä testattu tällä laitteella.

## Merkkikohtaiset ohjeet

### Mitsubishi Electric – CN105

| Nasta | Signaali | Kytke |
|---|---|---|
| 1 | +12 V | LM2596 IN+ (säädetty 5,0 V:iin) |
| 2 | GND | GND (LM2596 IN−, ESP32 GND – suoraan) |
| 3 | +5 V | tasomuuntimen HV (vain referenssi, ei ESP32:n virtalähteeksi) |
| 4 | TX (yksiköltä) | tasomuunnin H2 → L2 → RX (GPIO16 / XIAO D7) |
| 5 | RX (yksikölle) | tasomuunnin H1 ← L1 ← TX (GPIO17 / XIAO D6) |

- Liitin JST PA 2,0 mm: kuori PAP-05V-S, kontaktit SPHD-002T-P0.5 (johdin AWG 28–24).
- 2400 baud, 8 databittiä, parillinen pariteetti, 1 stop-bitti.
- Vikakoodit näkyvät muodossa koodi+alakoodi (heksana), esim. `0601`.
- Osa malleista: CN105 on lähellä kaukosäätimen vastaanotinta; malleissa, joissa Wi-Fi-moduuli on jo
  liitetty CN105:een, se pitää irrottaa.

### Panasonic – CN-CNT

| Nasta | Signaali (yleinen järjestys, **mittaa**) |
|---|---|
| 1 | +5 V |
| 2 | TX (yksiköltä) |
| 3 | RX (yksikölle) |
| 4 | +12 V |
| 5 | GND |

- Liitin JST PA 2,0 mm: PAP-05V-S + SPHD-002T-P0.5.
- ESP32:n virta nastasta 1 (5 V) → ei step-downia. Jos mittaat, ettei 5 V riitä (ESP32 käynnistyy uudelleen),
  käytä nastaa 4 (12 V) ja LM2596:ta (säädä 5,0 V).
- 9600 8E1. Vikakoodeja ei lueta (vain yhteysvika).

### Mitsubishi Heavy – CNS (SPI)

| Nasta | Signaali | Kytke |
|---|---|---|
| 1 | +12 V | LM2596 IN+ (säädetty 5,0 V:iin) |
| 2 | SCK (yksiköltä) | tasomuunnin H1 → L1 → SCK (GPIO18 / XIAO D1 = GPIO3) |
| 3 | MOSI (yksiköltä) | tasomuunnin H2 → L2 → MOSI (GPIO19 / XIAO D2 = GPIO4) |
| 4 | MISO (yksikölle) | tasomuunnin H3 ← L3 ← MISO (GPIO23 / XIAO D3 = GPIO5) |
| 5 | GND | GND (suoraan ESP32:n GND:hen) |

- Liitin JST XH 2,5 mm: kuori XHP-5, kontaktit SXH-001T-P0.6 (Partcon XHP-5 sisältää pinnit).
- Tasomuunnin tarvitaan aina (5 V:n SPI). Älä käytä MISO:lle klassisella ESP32:lla GPIO12:ta (käynnistysnasta).
- Yksikkö lähettää kehyksen noin 40 ms:n välein; vikakoodi näkyy muodossa `E<n>`.

### Midea ja Midea-pohjaiset rinnakkaismerkit (malleissa, joissa on USB-muotoinen Wi-Fi-moduulipaikka)

| USB-A-nasta | Signaali |
|---|---|
| 1 (VBUS) | +5 V → ESP32 5V/VIN ja tasomuuntimen HV |
| 2 (D−) | UART, 5 V TTL (suunta mallikohtainen) |
| 3 (D+) | UART, 5 V TTL |
| 4 | GND |

- Sisäyksikön Wi-Fi-moduulipaikka on USB-A-**naaras**, mutta se **ei ole USB-väylä**: D−/D+ ovat UART-linjat.
  Älä kytke siihen tietokonetta tai muuta USB-laitetta.
- Tarvitset USB-A-**urosliittimen** (koottava tai johdollinen). Kytke D− ja D+ tasomuuntimen (H1/H2 ↔ L1/L2) kautta ESP32:n RX/TX-nastoihin (TX → L1/H1, RX ← H2/L2).
  Jos yksikkö ei vastaa, vaihda RX/TX päittäin.
- 5 V tulee liitännästä → **ei step-downia**.
- 9600 8N1. Vikakoodeja ei vielä lueta (vain yhteysvika).

### Daikin – S21

| Nasta | Signaali |
|---|---|
| 1 | ei käytössä |
| 2 | TX (yksiköltä), 5 V |
| 3 | RX (yksikölle), 5 V |
| 4 | VCC (yli 5 V, mallikohtainen – **mittaa**) → LM2596 IN+ |
| 5 | GND |

- Liitin JST EH 2,5 mm: kuori EHR-5, kontaktit SEH-001T-P0.6. (XH-kuori ei sovi EH-otsikkoon.)
- 2400 8E2. Vikakoodeja ei vielä lueta (vain yhteysvika).
- Varmista ennen kytkemistä, että LM2596:n lähtö on 5,0 V.

### Toshiba – CN22

| Nasta | Signaali |
|---|---|
| 1 | TX (yksiköltä, sininen) → tasomuunnin H2 → L2 → RX |
| 2 | GND |
| 3 | +5 V → ESP32 5V/VIN ja tasomuuntimen HV |
| 4 | RX (yksikölle, valkoinen) ← tasomuunnin H1 ← L1 ← TX |
| 5 | **älä kytke** |

- Liitin JST PA 2,0 mm: PAP-05V-S + SPHD-002T-P0.5. Vanhoissa malleissa liitin on 4-napainen; niihin
  tarvitaan Toshiban sovitinkaapeli 43T60480.
- 5 V tulee liitännästä → **ei step-downia**.
- 9600 8E1. Vikakoodi luetaan (heksana).

### Gree / Sinclair (ja muut Gree-pohjaiset)

| Nasta | Signaali (yleinen järjestys, **mittaa**) |
|---|---|
| 1 | +5 V |
| 2 | RX (yksikölle) |
| 3 | TX (yksiköltä) |
| 4 | GND |

- Wi-Fi-moduulin liitin vaihtelee malleittain; vertaa alkuperäiseen Wi-Fi-moduuliin tai mittaa ennen kytkemistä.
- 5 V tulee liitännästä → **ei step-downia**.
- 4800 8E1. Vikakoodeja ei vielä lueta (vain yhteysvika).

## Lähteet ja lisenssit

Protokollien rakenne ja testikehykset perustuvat seuraaviin avoimiin projekteihin. Molaplanin koodi on omaa;
MIT/BSD-lisensoitujen projektien rakenteita on siirretty lisenssin ehtoja noudattaen, GPL-lisensoiduista on
käytetty vain protokollan kuvausta (kehysrakenne, ei koodia).

| Merkki | Projekti | Lisenssi |
|---|---|---|
| Mitsubishi Electric CN105 | MitsubishiCN105ESPHome (echavet) | BSD-2-Clause |
| Mitsubishi Electric CN105 | HeatPump (SwiCago) | GPL-3.0 (vain protokollan kuvaus) |
| Mitsubishi Heavy CNS | MHI-AC-Ctrl (absalom-muc) | MIT |
| Midea | MideaUART (dudanov) | MIT |
| Panasonic CN-CNT | esphome-panasonic-ac (DomiStyle) | MIT |
| Daikin S21 | esphome-daikin-s21 (joshbenner) | GPL-3.0 (vain protokollan kuvaus) |
| Daikin S21 | ESP32-Faikin (RevK), protokollakuvaus | vain kuvaus, ei koodia |
| Gree | esphome_gree_ac | GPL-3.0 (vain protokollan kuvaus) |
| Toshiba | esphome_toshiba_suzumi | GPL-3.0 (vain protokollan kuvaus) |

Valmistajien nimet ovat omistajiensa tavaramerkkejä. Molaplan ei ole niiden valmistajien hyväksymä tuote.
