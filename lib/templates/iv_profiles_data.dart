// Generated from /workspace/etaohjaus/ivprofiles.js (register maps read from the
// manufacturers' public Modbus documents). Shown in the app as EXAMPLES TO VERIFY.
// ignore_for_file: lines_longer_than_80_chars
const ivProfilesJson = r'''
[
 {
  "id": "airfi",
  "brand": "Airfi",
  "model": "Airfi Model 60/100/130/150/250/350 (rekisterikartta v3.4–3.6)",
  "verified": true,
  "src": "https://airfi.fi/app/uploads/2024/10/airfi_modbus_register_v3.4_en.pdf",
  "tcp": {
   "port": 502,
   "unit": 1
  },
  "offset": 0,
  "fanMax": 5,
  "notes": [
   "Virallinen Airfi Modbus-rekisterikartta v3.4 ja Airfin oma Home Assistant -integraatio (airfioyab/airfi-homeassistant). Modbus TCP portti 502, unit id 1.",
   "Osoite = rekisterin numero (3x00004 → 4, 4x00001 → 1); osoite 0 hylätään. Tarkistettu Airfin HA-integraation lähdekoodista.",
   "Laite lukitsee liian usein kysyvän asiakkaan hetkeksi ja sallii usein vain yhden Modbus TCP -yhteyden. Molaplan lukee enintään 20 rekisteriä kerrallaan, vähintään 15 s välein, 100 ms tauoin.",
   "Kirjoitus FC6:lla (yksi rekisteri). Lämpötilat ×0,1 °C."
  ],
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila (T1)",
    "fn": "ir",
    "a": 4,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma (T2)",
    "fn": "ir",
    "a": 5,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma (T3)",
    "fn": "ir",
    "a": 6,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma (T4)",
    "fn": "ir",
    "a": 7,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply_room",
    "name": "Tuloilma huoneeseen (T5)",
    "fn": "ir",
    "a": 8,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_humidity",
    "name": "Kosteus",
    "fn": "ir",
    "a": 23,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "%"
   },
   {
    "key": "iv_fan",
    "name": "Puhallinnopeus",
    "fn": "hr",
    "a": 1,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": ""
   },
   {
    "key": "setpoint",
    "name": "Tuloilman asetus",
    "fn": "hr",
    "a": 5,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "rw",
    "unit": "°C"
   },
   {
    "key": "filter_interval",
    "name": "Suodattimen vaihtoväli (krt/v)",
    "fn": "hr",
    "a": 8,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": "",
    "min": 0,
    "max": 6,
    "step": 1
   },
   {
    "key": "supply_direct",
    "name": "Tulopuhallin suoraohjaus",
    "fn": "hr",
    "a": 10,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": "%",
    "min": 25,
    "max": 100,
    "step": 5
   },
   {
    "key": "extract_direct",
    "name": "Poistopuhallin suoraohjaus",
    "fn": "hr",
    "a": 11,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": "%",
    "min": 25,
    "max": 100,
    "step": 5
   },
   {
    "key": "iv_filter",
    "name": "Suodatinhälytys (0 = ei)",
    "fn": "ir",
    "a": 37,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": ""
   }
  ],
  "conn": {
   "minIntervalS": 15,
   "requestDelayMs": 100,
   "connectDelayMs": 1000,
   "maxBatch": 20,
   "retryOnEmpty": true,
   "closeOnError": false
  },
  "ident": {
   "fn": "ir",
   "a": 1,
   "n": 8
  }
 },
 {
  "id": "zehnder_comfoair_e",
  "brand": "Zehnder",
  "model": "Zehnder ComfoAir E300 / E400 (read-only Modbus RTU)",
  "verified": true,
  "src": "https://github.com/remmob/comfoair",
  "tcp": null,
  "offset": 0,
  "notes": [
   "Read-only profile based on the ComfoAir E300/E400 integration's published register table. Its source uses the Modbus library's default holding-register space; the table is community documented, not a Zehnder-issued register manual. The installation must expose Modbus RTU; for IP use a separately powered RS485-to-TCP gateway.",
   "Register numbering and scaling follow the published table (temperature and humidity ×0.1). Verify the exact unit/gateway settings before use. All rows are read-only in Molaplan; no write controls are included.",
   "The ComfoAir integration's hardware notes warn not to power the gateway from the unit's 12 V output; use a separate power supply: https://github.com/remmob/comfoair"
  ],
  "conn": {
   "framing": "rtu",
   "minIntervalS": 15,
   "requestDelayMs": 100,
   "closeOnError": false
  },
  "regs": [
   {"key": "device_status", "name": "Laitteen tila (raaka arvo)", "fn": "hr", "a": 101, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "language", "name": "Laitteen kieli (raaka arvo)", "fn": "hr", "a": 105, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "firmware", "name": "Laiteohjelmiston versio (raaka arvo)", "fn": "hr", "a": 110, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "orientation", "name": "Asennussuunta (raaka arvo)", "fn": "hr", "a": 111, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "model_number", "name": "Laitemalli (raaka arvo)", "fn": "hr", "a": 112, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "bootloader", "name": "Bootloader / laiteversio (raaka arvo)", "fn": "hr", "a": 113, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "temperature_out", "name": "Ulkoilma", "fn": "hr", "a": 300, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "temperature_preheater", "name": "Esilämmittimen lämpötila", "fn": "hr", "a": 301, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "iv_supply", "name": "Tuloilma", "fn": "hr", "a": 303, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "iv_extract", "name": "Poistoilma", "fn": "hr", "a": 304, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "iv_exhaust", "name": "Jäteilma", "fn": "hr", "a": 305, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "humidity_out", "name": "Ulkoilman kosteus", "fn": "hr", "a": 306, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "humidity_supply", "name": "Tuloilman kosteus", "fn": "hr", "a": 307, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "humidity_extract", "name": "Poistoilman kosteus", "fn": "hr", "a": 308, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "humidity_exhaust", "name": "Jäteilman kosteus", "fn": "hr", "a": 309, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "fan_extract", "name": "Poistopuhallin", "fn": "hr", "a": 310, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "fan_supply", "name": "Tulopuhallin", "fn": "hr", "a": 311, "t": "u16", "s": 0.1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "flow_extract", "name": "Poistoilmavirta", "fn": "hr", "a": 312, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "m³/h"},
   {"key": "flow_supply", "name": "Tuloilmavirta", "fn": "hr", "a": 313, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "m³/h"},
   {"key": "rpm_extract", "name": "Poistopuhaltimen nopeus", "fn": "hr", "a": 314, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "rpm"},
   {"key": "rpm_supply", "name": "Tulopuhaltimen nopeus", "fn": "hr", "a": 315, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "rpm"},
   {"key": "voltage_c1", "name": "Analogitulo C1", "fn": "hr", "a": 316, "t": "u16", "s": 0.01, "o": 0, "rw": "r", "unit": "V"},
   {"key": "voltage_rf", "name": "RF-jännite", "fn": "hr", "a": 317, "t": "u16", "s": 0.01, "o": 0, "rw": "r", "unit": "V"},
   {"key": "rf_enabled", "name": "RF käytössä (0/1)", "fn": "hr", "a": 318, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "preheater_state", "name": "Esilämmittimen tila (0/1)", "fn": "hr", "a": 319, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "flow_extract_setpoint", "name": "Poistoilmavirran asetusarvo", "fn": "hr", "a": 320, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "m³/h"},
   {"key": "flow_supply_setpoint", "name": "Tuloilmavirran asetusarvo", "fn": "hr", "a": 321, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "m³/h"},
   {"key": "temperature_outdoor_mean", "name": "Ulkolämpötilan keskiarvo", "fn": "hr", "a": 322, "t": "s16", "s": 0.1, "o": 0, "rw": "r", "unit": "°C"},
   {"key": "bypass_motor", "name": "Ohituspellin moottori (raaka arvo)", "fn": "hr", "a": 325, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "bypass_setpoint", "name": "Ohituspellin asetus", "fn": "hr", "a": 326, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "bypass_position", "name": "Ohituspellin asento", "fn": "hr", "a": 327, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "speed_analog", "name": "0–10 V nopeuspyyntö", "fn": "hr", "a": 328, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "speed_rf", "name": "RF nopeuspyyntö", "fn": "hr", "a": 329, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "speed_switch", "name": "3-asentokytkimen nopeuspyyntö", "fn": "hr", "a": 330, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "%"},
   {"key": "bathroom_switch", "name": "Kylpyhuonekytkin (raaka arvo)", "fn": "hr", "a": 331, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "defrost_cycles", "name": "Sulatusjaksot (24 h)", "fn": "hr", "a": 334, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "runtime_days", "name": "Käyntiaika", "fn": "hr", "a": 336, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": "vrk"},
   {"key": "fireplace_present", "name": "Takkatoiminto asennettu (0/1)", "fn": "hr", "a": 337, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "preheater_present", "name": "Esilämmitin asennettu (0/1)", "fn": "hr", "a": 338, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "exchanger_type", "name": "Lämmönsiirtimen tyyppi (raaka arvo)", "fn": "hr", "a": 344, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""},
   {"key": "comfort_humidity", "name": "Mukavuuskosteuden säätö (0/1)", "fn": "hr", "a": 345, "t": "u16", "s": 1, "o": 0, "rw": "r", "unit": ""}
  ]
 },
 {
  "id": "vallox",
  "brand": "Vallox",
  "model": "Vallox MV / 096 MV (Modbus RTU -käsikirja)",
  "verified": true,
  "src": "https://res.cloudinary.com/vallox/image/upload/v1701783910/FileStock/ValidManuals/Manual_Modbus_ENG.pdf",
  "tcp": null,
  "offset": 0,
  "fanMax": 5,
  "notes": [
   "Virallinen Vallox Modbus-käsikirja. lämpötilat senttikelvineinä (°C = (cK − 27315)/100); 4x4609 Koti/Poissa/Auto, 4x4612 tehostusajastin (min).",
   "Ei natiivia Modbus TCP:tä, käytä ESP32-RS485-yhdyskäytävää. Rekisteriosoitteiden nollapohja on oletus.",
   "Suodatin- ja jälkilämmitinrekistereitä ei löytynyt dokumentista. ne puuttuvat profiilista. Puhallustason ja prosentin vastaavuus on arvio."
  ],
  "regs": [
   {
    "key": "iv_extract",
    "name": "Poistoilma",
    "fn": "ir",
    "a": 4354,
    "t": "u16",
    "s": 0.01,
    "o": -273.15,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma",
    "fn": "ir",
    "a": 4355,
    "t": "u16",
    "s": 0.01,
    "o": -273.15,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "ir",
    "a": 4356,
    "t": "u16",
    "s": 0.01,
    "o": -273.15,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma",
    "fn": "ir",
    "a": 4358,
    "t": "u16",
    "s": 0.01,
    "o": -273.15,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_fan",
    "name": "Puhallin (Koti-nopeus %)",
    "fn": "hr",
    "a": 20507,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": ""
   }
  ]
 },
 {
  "id": "enervent",
  "brand": "Enervent",
  "model": "Enervent eAir / Pingvin (Modbus-rekisteritaulukko, doc.enervent.com #59)",
  "verified": true,
  "src": "https://doc.enervent.com/out/out.ViewDocument.php?documentid=59",
  "tcp": null,
  "offset": 0,
  "fanMax": null,
  "notes": [
   "Virallinen Enervent-taulukko. lämpötilat hreg×10 (°C), puhallinnopeus %, coil 1 Poissa, coil 10 Manuaalitehostus, coil 0 Pysäytys, coil 32 jälkilämmittimen tila.",
   "Suodatinhälytysrekisteriä ja puhallustason asetusrekisteriä ei varmistettu. puhallintaso on vain luku (nopeus %), tilat ohjataan coileilla. Baudinopeus 9600/19200/115200, tarkista koneen asetus."
  ],
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "hr",
    "a": 6,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma",
    "fn": "hr",
    "a": 8,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma",
    "fn": "hr",
    "a": 9,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma",
    "fn": "hr",
    "a": 10,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "setpoint",
    "name": "Tuloilman asetus",
    "fn": "hr",
    "a": 135,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "rw",
    "unit": "°C"
   },
   {
    "key": "iv_heater",
    "name": "Jälkilämmitin päällä",
    "fn": "coil",
    "a": 32,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": ""
   }
  ]
 },
 {
  "id": "swegon_casa",
  "brand": "Swegon",
  "model": "Swegon CASA (Genius / Smart, Modbus Register SCB 4.3)",
  "verified": true,
  "src": "https://www.swegon.com/globalassets/digizuite/18172-en-casa_modbusregisters_en.pdf",
  "tcp": null,
  "offset": -1,
  "fanMax": 5,
  "notes": [
   "Virallinen Swegon-PDF. 4x5001 tila (0 Pysäytys, 1 Poissa, 2 Koti, 3 Tehostus), 4x5002 takkatoiminto, 4x5304 Koti-puhallinnopeus %, 3x6201–6205 lämpötilat (0,1 °C).",
   "Rekisteriosoite = numero − 1 (Modicon-tyyli, olettamus). Oletusbaudi tarkistettava koneen paneelista. Suodatinhälytystä ja jälkilämmittimen päälle/pois-tilaa ei varmistettu, puuttuvat profiilista."
  ],
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "ir",
    "a": 6201,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma",
    "fn": "ir",
    "a": 6203,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma",
    "fn": "ir",
    "a": 6204,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma",
    "fn": "ir",
    "a": 6205,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_fan",
    "name": "Koti-tilan tulopuhallin %",
    "fn": "hr",
    "a": 5304,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": ""
   },
   {
    "key": "setpoint",
    "name": "Tuloilman asetus",
    "fn": "hr",
    "a": 5101,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "rw",
    "unit": "°C"
   },
   {
    "key": "iv_heater",
    "name": "Jälkilämmitys (yhdistetty)",
    "fn": "ir",
    "a": 6317,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "%"
   }
  ]
 },
 {
  "id": "flexit_nordic",
  "brand": "Flexit",
  "model": "Flexit Nordic (GO, sisäänrakennettu Modbus RTU)",
  "verified": true,
  "src": "https://flexitwebsiteprodstorage.blob.core.windows.net/product-documents/2883",
  "tcp": null,
  "offset": 0,
  "fanMax": null,
  "notes": [
   "Virallinen Flexit-taulukko ja ohje 117989-01. RTU 9600/19200, pariteetti Even/None/Odd. Osoite = taulukon numero (0-pohjainen, ks. Flexitin ohje). Liukuluvut FLOAT32, korkea sana ensin."
  ],
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "ir",
    "a": 1,
    "t": "f32",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma",
    "fn": "ir",
    "a": 5,
    "t": "f32",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma",
    "fn": "ir",
    "a": 9,
    "t": "f32",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma",
    "fn": "ir",
    "a": 13,
    "t": "f32",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_heater",
    "name": "Sähkölämmitin %",
    "fn": "hr",
    "a": 13,
    "t": "f32",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": "%"
   }
  ]
 },
 {
  "id": "ilto",
  "brand": "Ilto (Swegon)",
  "model": "ILTO Premium Modbus GW (ILTO MBUS), rekisterit 1.1",
  "verified": true,
  "src": "https://serviceportal.swegon.com/fi/docs/ilto_mbus_mb_reg_1_1_customer_premium",
  "tcp": null,
  "offset": -1,
  "fanMax": 5,
  "notes": [
   "Virallinen Swegon-palveluportaalin dokumentti. 4x4100 tila (0 Poissa, 1 Normaali, 2 Tehostus), 4x8002 puhallintaso 1–5, 4x8004 takkaimpulssi, 3x0333–3x0337 lämpötilat (0,1 °C), 3x0369 suodatinvahti."
  ],
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "ir",
    "a": 333,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma",
    "fn": "ir",
    "a": 336,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma",
    "fn": "ir",
    "a": 335,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma",
    "fn": "ir",
    "a": 337,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_fan",
    "name": "Puhallinnopeus",
    "fn": "hr",
    "a": 8002,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "rw",
    "unit": ""
   },
   {
    "key": "iv_filter",
    "name": "Suodatinvahtihälytys",
    "fn": "ir",
    "a": 369,
    "t": "u16",
    "s": 1,
    "o": 0,
    "rw": "r",
    "unit": ""
   },
   {
    "key": "iv_heater",
    "name": "Jälkilämmitin (vastus) päällä",
    "fn": "ir",
    "a": 329,
    "t": "u16",
    "s": 100,
    "o": 0,
    "rw": "r",
    "unit": ""
   },
   {
    "key": "setpoint",
    "name": "Tuloilman asetus",
    "fn": "hr",
    "a": 8003,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "rw",
    "unit": "°C"
   }
  ]
 },
 {
  "id": "nibe_s",
  "brand": "NIBE",
  "model": "NIBE S1155 / S1255 (Modbus TCP, M12676EN)",
  "verified": true,
  "src": "https://www.nibe.eu/download/18.3db69dc1795e0d992c5722/1622634529178/Modbus%20S-series%20EN%20M12676EN-1.pdf",
  "tcp": {
   "port": 502,
   "unit": 1
  },
  "offset": 0,
  "kind": "heatpump",
  "notes": [
   "Virallinen NIBE M12676EN. Modbus TCP päälle valikosta 7.5.9, portti 502. Lukurekisterit FC04, kerroin 10 (×0,1 °C).",
   "SMO S40, VVM S320/S325 ja F2120 käyttävät eri numeroita – tarkista oman mallisi lista (valikko 7.5.9 → vie USB:lle)."
  ],
  "conn": {
   "minIntervalS": 15,
   "requestDelayMs": 100
  },
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila (BT1)",
    "fn": "ir",
    "a": 1,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_supply",
    "name": "Menovesi (BT2)",
    "fn": "ir",
    "a": 5,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_return",
    "name": "Paluuvesi (BT3)",
    "fn": "ir",
    "a": 7,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_dhw_top",
    "name": "Käyttövesi ylä (BT7)",
    "fn": "ir",
    "a": 8,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_dhw_charge",
    "name": "Käyttöveden lataus (BT6)",
    "fn": "ir",
    "a": 9,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_brine_in",
    "name": "Keruuliuos sisään (BT10)",
    "fn": "ir",
    "a": 10,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_brine_out",
    "name": "Keruuliuos ulos (BT11)",
    "fn": "ir",
    "a": 11,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_room",
    "name": "Huonelämpötila (BT50)",
    "fn": "ir",
    "a": 26,
    "t": "s16",
    "s": 0.1,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   }
  ]
 },
 {
  "id": "thermia_genesis",
  "brand": "Thermia",
  "model": "Thermia Genesis: Atlas, Calibra, Diplomat Inverter (Modbus 17.1)",
  "verified": true,
  "src": "https://www.geotherma.be/wp-content/uploads/2026/02/Modbus-protocol-for-Genesis-platform-17.1-Calibra.pdf",
  "tcp": {
   "port": 502,
   "unit": 1
  },
  "offset": 0,
  "kind": "heatpump",
  "notes": [
   "Virallinen Thermia Genesis Modbus 17.1. Modbus TCP: Asetukset / BMS, portti 502; unit id:llä ei ole väliä TCP:llä.",
   "Lämpötilat kertoimella 100 (×0,01 °C). Osoitteet ilman 30001-siirtymää (13 = 30014)."
  ],
  "conn": {
   "minIntervalS": 15,
   "requestDelayMs": 100
  },
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkolämpötila",
    "fn": "ir",
    "a": 13,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_supply",
    "name": "Menovesi (järjestelmä)",
    "fn": "ir",
    "a": 12,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_cond_out",
    "name": "Lauhdutin ulos",
    "fn": "ir",
    "a": 9,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_cond_in",
    "name": "Lauhdutin sisään",
    "fn": "ir",
    "a": 8,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_brine_in",
    "name": "Keruuliuos sisään",
    "fn": "ir",
    "a": 10,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_brine_out",
    "name": "Keruuliuos ulos",
    "fn": "ir",
    "a": 11,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_dhw_top",
    "name": "Käyttövesi ylä",
    "fn": "ir",
    "a": 15,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "hp_discharge",
    "name": "Kuumakaasu",
    "fn": "ir",
    "a": 7,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   }
  ]
 },
 {
  "id": "nilan_cts602",
  "brand": "Nilan",
  "model": "Nilan CTS602 (HMI350T, Modbus versio 23) RS485-yhdyskäytävän kautta",
  "verified": true,
  "src": "https://www.en.nilan.dk/Files/Files/Engelsk/Downloads/7.%20Modbus%20-%20BACnet/CTS602_w_HMI350T_Modbus.pdf",
  "offset": 0,
  "kind": "ventilation",
  "notes": [
   "Virallinen Nilan 52173104 (rev. 22.11.2023). CTS602 on RS485 (19200 8E1, osoite oletuksena 30): tarvitset RS485 → Modbus TCP -yhdyskäytävän.",
   "Lämpötilat ×0,01 °C. Laite ei tue FC6:ta (kirjoitus vain FC16), joten esiasetus on vain luku."
  ],
  "conn": {
   "minIntervalS": 15,
   "requestDelayMs": 100
  },
  "regs": [
   {
    "key": "temperature_out",
    "name": "Ulkoilma (T1)",
    "fn": "ir",
    "a": 201,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply",
    "name": "Tuloilma ennen lämmitintä (T2)",
    "fn": "ir",
    "a": 202,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_extract",
    "name": "Poistoilma (T3)",
    "fn": "ir",
    "a": 203,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_exhaust",
    "name": "Jäteilma (T4)",
    "fn": "ir",
    "a": 204,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "iv_supply_room",
    "name": "Tuloilma lämmittimen jälkeen (T7)",
    "fn": "ir",
    "a": 207,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   },
   {
    "key": "temperature_outdoor",
    "name": "Ulkolämpötila (T8)",
    "fn": "ir",
    "a": 208,
    "t": "s16",
    "s": 0.01,
    "o": 0,
    "rw": "r",
    "unit": "°C"
   }
  ]
 }
]
''';
