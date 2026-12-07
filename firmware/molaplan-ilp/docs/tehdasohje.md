# Molaplan ILP -ohjain: laitteiden valmistelu myyntiin

Tämä ohje on myyjälle / valmistajalle. Asiakkaan ohje on tiedostossa `kayttoonotto.md`.

## Tarvitset

- ESP32-laitteen (ohjain, jossa IR-lähetin ja lämpötila-anturi) ja USB-kaapelin
- Python 3:n ja tämän repon
- Molaplan-tilipalvelun hallinta-avaimen ympäristömuuttujassa `MOLAPLAN_SUPABASE_TOKEN`
  (tai `--sql`-valinnan, jos avainta ei ole käsillä)
- Uusimman julkaisun tiedoston `molaplan-ilp-esp32-factory.bin`
  (GitHub-julkaisu tai `firmware/molaplan-ilp/tools/make_release.sh`)

## Vaiheet

1. Asenna työkalut kerran:
   `pip install -r tool/factory/requirements.txt`
2. Kytke laite USB:llä ja aja:
   `python3 tool/factory/provision.py --port /dev/ttyUSB0 --flash molaplan-ilp-esp32-factory.bin --out labels/`
   Windowsissa portti on esim. `COM5`. Usealle laitteelle peräkkäin lisää `--count 10`; työkalu pyytää
   kytkemään seuraavan laitteen.
   **Kortti**: `--board esp32` (oletus, klassinen ESP32) tai `--board xiao-c3` (Seeed Studio XIAO ESP32-C3).
   Valitse samaa korttia vastaava tehdaskuva: `molaplan-ilp-esp32-factory.bin` tai `molaplan-ilp-xiao-c3-factory.bin`
   (työkalu kieltäytyy väärästä kuvasta ja tarkistaa, että laite ilmoittaa saman kortin). Työkalu valitsee
   esptoolille oikean sirun (esp32 / esp32c3) ja kirjoittaa yhdistetyn kuvan osoitteeseen 0x0 (C3:n bootloader on
   osoitteessa 0x0, klassisen ESP32:n kuvassa 0x1000). C3 kytketään USB-C:llä; sen USB-portti katoaa hetkeksi
   uudelleenkäynnistyksessä, ja työkalu odottaa sen paluuta. Jos kortti ei mene ohjelmointitilaan, pidä BOOT
   painettuna, paina RESET ja vapauta BOOT. Kortti tulostuu tarraan ja `provisioned.csv`-lokiin. *Testaamatta laitteella.*
   **Laiteversio**: `--variant ir` (oletus, IR + oma lämpöanturi) tai `--variant wired` (versio B, johdotettu
   sisäyksikköön). Versiolle B voi esiasettaa merkin: `--brand mitsubishi_cn105 | panasonic_cnt | mhi_spi |
   midea | daikin_s21 | toshiba | gree`. Versio ja merkki tallentuvat laitteeseen (säilyvät tehdasasetuksiin
   palautuksessa) ja tulostuvat tarraan. Ostaja voi vaihtaa merkin sovelluksessa.
3. Työkalu
   - ohjelmoi laitteen,
   - luo laitteelle oman tunnuksen, salaisuuden, 8-numeroisen asetuskoodin ja kertakäyttöisen lunastuskoodin,
   - kirjoittaa tunnuksen ja salaisuuden laitteeseen (laite hyväksyy tämän vain kerran),
   - rekisteröi laitteen tilipalveluun lunastamattomana (palveluun menee vain tiivisteet, ei koodeja),
   - tekee tarran `labels/<tunnus>.png` ja `.pdf`.
4. Tulosta tarra ja kiinnitä se laitteeseen ja pakkaukseen. Säilytä tarroja kuin avaimia, kunnes ne ovat
   paikallaan. Koodit eivät tule näytölle eivätkä lokiin; `labels/provisioned.csv` sisältää vain tunnukset.
5. Kokeile ilman laitetta ja rekisteröintiä: `--dry-run --out /tmp/labels`.

Ilman hallinta-avainta: `--sql rekisteroinnit.sql` kirjoittaa SQL:n, jonka voi ajaa myöhemmin tilipalvelun
SQL-editorissa (sisältää vain tiivisteet).

## Tärkeää

- Tehdasasetusten palautus laitteella (painike yli 10 s) poistaa Wi-Fi- ja lämpöpumppuasetukset, mutta ei
  tunnusta eikä omistajuutta. Laitteen vapauttaa uudelle omistajalle vain nykyinen omistaja sovelluksessa
  (Edistyneet › Vapauta laite), jolloin sovellus antaa uuden lunastuskoodin. Tarran vanha koodi ei toimi enää.
- Laiteohjelmiston päivitykset ovat allekirjoitettuja; laite hakee ne itse julkaisusta.
