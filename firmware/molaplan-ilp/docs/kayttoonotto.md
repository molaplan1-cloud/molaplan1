# Molaplan ILP -ohjaimen käyttöönotto

1. **Luo Molaplan-tili** sovelluksessa (Android, Windows tai selaimessa molaplan.com/app).
2. **Lisää laite tiliisi**: Asetukset › Ostetut Molaplan-laitteet › Lisää ostettu laite. Lue tarran QR-koodi
   tai kirjoita lunastuskoodi (10 merkkiä, esim. ABCD-EFGH-23). Laite liitetään tiliisi, eikä koodi toimi sen
   jälkeen kenellekään muulle.
3. **Kytke laite virtaan** lämpöpumpun sisäyksikön lähelle niin, että laitteesta on näköyhteys sisäyksikköön.
4. **Yhdistä laite kodin Wi-Fi-verkkoon**: liity puhelimella tai tietokoneella verkkoon **Molaplan-XXXX**
   (salasana on tarran 8-numeroinen asetuskoodi). Asetussivu avautuu itsestään; jos ei, avaa
   `http://192.168.4.1`. Valitse kodin verkko ja anna sen salasana. Voit antaa tiedot myös sovelluksesta:
   laitteen näkymä › Edistyneet › Wi-Fi-asetus.
   Jos laitteen omaa verkkoa ei näy, pidä laitteen painiketta pohjassa 3 sekuntia.
5. **Valitse lämpöpumpun merkki**: laitteen näkymä › Edistyneet › Lämpöpumpun merkki.

**Versio B (johdotettu sisäyksikköön)**: laite kytketään IR-yhteyden sijaan sisäyksikön huolto- / Wi-Fi-liitäntään,
ks. [johdotus.md](johdotus.md) (turvallisuusohje, merkkikohtaiset kytkennät) ja [osaluettelo.md](osaluettelo.md).
Valitse silloin Edistyneet › Laitteen versio = Johdotettu sisäyksikköön ja sen alta sisäyksikön liitäntä (merkki).
Laitteen näkymä näyttää lämpöpumpun oman tilan: huonelämpö sisäyksikön anturista, ulkolämpötila, kompressori,
sulatus ja sisäyksikön vikakoodi (jos merkki kertoo ne).

Valmista. Laitteen näkymässä näet asetetun lämpötilan, huonelämpötilan, tilan, puhaltimen, virran, onko laite
yhteydessä, mahdolliset viat ja viimeisimmän päivityksen ajan. Ohjaus toimii myös kodin ulkopuolelta.

## Laitteen oma sivu kotiverkossa

Laitteella on oma termostaattisivu kotiverkossa (laitteen osoite näkyy reitittimessä nimellä Molaplan-XXXX).
Sivu kysyy tarran asetuskoodin. Liian monen väärän yrityksen jälkeen sivu odottaa hetken ennen uutta yritystä.

## Ilmoitukset

Molaplan ilmoittaa, jos laite katkeaa verkosta yli 5 minuutiksi tai siihen tulee vika.
Androidilla ilmoitukset tulevat sovellukseen. iPhonessa lisää molaplan.com/app Koti-valikkoon ja ota
ilmoitukset käyttöön laitteen näkymässä (Edistyneet › Ilmoitukset tähän selaimeen).

## Vikatilanteet

| Näkymässä | Mitä tehdä |
|---|---|
| Ei Wi-Fi-yhteyttä | Tarkista kodin verkko. Laite yrittää uudelleen itse; tarvittaessa anna Wi-Fi uudelleen (kohta 4). |
| Ei yhteyttä Molaplan-palveluun | Kodin internetyhteys katkesi. Laite toimii omalla sivullaan kotiverkossa. |
| Lämpötila-anturi ei vastaa | Irrota laite virrasta hetkeksi. Jos vika jatkuu, ota yhteys myyjään. |
| Lämpöpumpun merkkiä ei ole valittu | Valitse merkki kohdasta Edistyneet. |
| Ohjauskäsky ei mennyt perille | Tarkista, että laitteesta on näköyhteys sisäyksikköön, ja kokeile toista merkin vaihtoehtoa. |
| Huonelämpö alle jäätymisrajan / poikkeuksellisen korkea | Tarkista lämpöpumppu ja tila. |
| Laite ei ole yhteydessä | Tarkista laitteen virta ja kodin verkko. |

## Myynti tai luovutus eteenpäin

Edistyneet › Vapauta laite. Saat uuden kertakäyttöisen lunastuskoodin, jonka annat uudelle omistajalle.
Laitteen tehdasasetusten palautus (painike yli 10 sekuntia) ei vapauta laitetta tililtäsi.
