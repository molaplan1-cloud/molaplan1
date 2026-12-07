# Molaplan ILP, versio B: johdotus sisäyksikön huolto- / Wi-Fi-liitäntään

Versio B ei käytä IR-lähetintä. Se liitetään sisäyksikön huolto- tai Wi-Fi-moduuliliitäntään ja lukee
lämpöpumpun todellisen tilan: asetuslämpötila, huonelämpö (sisäyksikön anturi), tila, puhallin, lamellit,
ulkolämpötila ja kompressorin tieto (jos merkki kertoo ne) sekä sisäyksikön vikakoodit.

> **Tila: testaamatta laitteella.** Protokollat perustuvat avoimen lähdekoodin toteutuksiin (ks. lopusta) ja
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

## Yleinen kytkentä

```
 Sisäyksikön liitäntä            Molaplan ILP (versio B)
 ───────────────────            ─────────────────────────────────────────────────
 12 V (tai VCC) ──► LM2596 (säädetty 5,0 V) ──► ESP32 5V/VIN       (vain jos liitäntä ei anna 5 V:a)
 5 V  ──────────────────────────────────────► ESP32 5V/VIN + tasomuuntimen HV
 GND  ──────────────────────────────────────► ESP32 GND + tasomuuntimen GND
 TX (5 V) ──► tasomuunnin HV1 ── LV1 ──► ESP32 GPIO16 (RX)
 RX (5 V) ◄── tasomuunnin HV2 ── LV2 ◄── ESP32 GPIO17 (TX)
                tasomuuntimen LV = ESP32 3V3, HV = 5 V
```

- Tasomuunnin: Pololu 2595 (4 kanavaa, kaksisuuntainen). LV-puoli ESP32:n 3,3 V:iin, HV-puoli 5 V:iin.
  ESP32:n nastat eivät kestä 5 V:a, joten tasomuunnin tarvitaan kaikille merkeille.
- ESP32:n oletusnastat: UART RX = GPIO16, TX = GPIO17; Mitsubishi Heavy (SPI): SCK = GPIO18, MOSI = GPIO19,
  MISO = GPIO23. Nastat voi vaihtaa `config`-komennolla (`"pins":{"rx":..,"tx":..}`); GPIO6–11 (flash) eivät käy.
- Merkki / protokolla valitaan sovelluksessa: laitteen näkymä › Edistyneet › Laitteen versio = Johdotettu,
  sitten Sisäyksikön liitäntä (merkki). Tehtaalla: `provision.py --variant wired --brand <id>`.
- Jos yhteyttä ei tule 30 sekunnissa, sovellus näyttää vian "Ei yhteyttä sisäyksikköön". Tarkista silloin
  TX/RX-suunta (vaihda päittäin), maa ja merkki.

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
| 2 | GND | GND (LM2596 IN−, ESP32 GND, tasomuunnin GND) |
| 3 | +5 V | tasomuuntimen HV (vain referenssi, ei ESP32:n virtalähteeksi) |
| 4 | TX (yksiköltä) | tasomuunnin HV1 → LV1 → GPIO16 |
| 5 | RX (yksikölle) | tasomuunnin HV2 ← LV2 ← GPIO17 |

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
| 2 | SCK (yksiköltä) | tasomuunnin HV1 → LV1 → GPIO18 |
| 3 | MOSI (yksiköltä) | tasomuunnin HV2 → LV2 → GPIO19 |
| 4 | MISO (yksikölle) | tasomuunnin HV3 ← LV3 ← GPIO23 |
| 5 | GND | GND |

- Liitin JST XH 2,5 mm: kuori XHP-5, kontaktit SXH-001T-P0.6 (Partcon XHP-5 sisältää pinnit).
- Tasomuunnin tarvitaan aina (5 V:n SPI). Älä käytä MISO:lle GPIO12:ta (käynnistysnasta).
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
- Tarvitset USB-A-**urosliittimen** (koottava tai johdollinen). Kytke D− ja D+ tasomuuntimen kautta GPIO16/17:ään.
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
| 1 | TX (yksiköltä, sininen) → tasomuunnin → GPIO16 |
| 2 | GND |
| 3 | +5 V → ESP32 5V/VIN ja tasomuuntimen HV |
| 4 | RX (yksikölle, valkoinen) ← tasomuunnin ← GPIO17 |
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
