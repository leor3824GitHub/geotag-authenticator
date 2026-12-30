import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The app follows the phone's language settings and keeps no setting of its own.
/// Also list a new language in android/app/src/main/res/xml/locales_config.xml.
const supportedLanguages = [Locale('en'), Locale('fil')];

Locale resolveLanguage(List<Locale>? preferred, Iterable<Locale> supported) => basicLocaleListResolution([
  // "tl" is Tagalog, which older phones use for Filipino.
  for (final locale in preferred ?? const <Locale>[]) locale.languageCode == 'tl' ? const Locale('fil') : locale,
], supported);

/// Opens the phone's language selector: for this app alone on Android 13 and later, otherwise for the whole phone.
Future<void> openLanguageSettings() => const MethodChannel('geotag/language').invokeMethod<void>('openSettings');

extension Translate on BuildContext {
  bool get isFilipino => Localizations.localeOf(this).languageCode == 'fil';

  /// The English text is the key, so a server message that is not listed below still shows in English.
  String t(String english, [Map<String, Object> values = const {}]) {
    final text = isFilipino ? filipino[english] ?? english : english;
    return text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (match) => '${values[match[1]] ?? match[0]}');
  }
}

const filipino = {
  // Home
  'Change language': 'Palitan ang wika',
  'Appearance': 'Itsura',
  'Same as phone': 'Gaya ng sa phone',
  'Light': 'Maliwanag',
  'Dark': 'Madilim',
  'The language settings could not be opened. Open them from your phone settings.':
      'Hindi mabuksan ang language settings. Buksan ito mula sa settings ng phone mo.',
  'Your phone signs the photo with its time and location, so that others can check it later. '
          'Anyone with the code can see the day, the approximate place and the distance from the project.':
      'Sina-sign ng phone mo ang photo kasama ang oras at location nito, para ma-check ito ng iba. '
      'Makikita ng sinumang may code ang araw, ang tinatayang lugar at ang layo nito sa project.',
  'Contract ID': 'Contract ID',
  'Enter a contract ID': 'I-type ang contract ID',
  'Another project on this contract': 'Ibang project sa contract na ito',
  'Cancel': 'Kanselahin',
  'Printed on the project billboard': 'Naka-print sa billboard ng project',
  'Use only letters, numbers, dots, hyphens and underscores.':
      'Letra, numero, tuldok, gitling (-) at underscore (_) lang ang puwede.',
  'No project has this contract ID.': 'Walang project na may ganitong contract ID.',
  'This contract covers several projects. Choose the one you are at.':
      'Maraming project ang sakop ng contract na ito. Piliin kung nasaan ka.',
  'Open camera': 'Buksan ang camera',
  'Your captures': 'Mga kuha mo',
  'Sending…': 'Ipinapadala…',
  'Send now': 'Ipadala na',
  'Photos you take appear here with their verification codes.':
      'Dito lalabas ang mga photo na kinunan mo, kasama ang verification code ng bawat isa.',
  'An independent civic-tech tool. Not an official portal or audit determination of COA, DBM, DPWH, '
          'or any Philippine government agency.':
      'Independent na civic-tech tool ito. Hindi ito opisyal na portal o audit determination ng COA, DBM, DPWH '
      'o alinmang ahensya ng gobyerno ng Pilipinas.',
  'Waiting to send': 'Naghihintay maipadala',
  'Not accepted': 'Hindi tinanggap',
  'No contract ID': 'Walang contract ID',
  'Offline capture: lower trust, does not count toward public status':
      'Offline capture: mas mababa ang tiwala rito, at hindi ito binibilang sa public status',
  'Resembles an earlier photo': 'Kahawig ng mas naunang photo',
  'Remove from this phone': 'Alisin sa phone na ito',
  'Remove from this phone?': 'Alisin sa phone na ito?',
  'Keep the code {code} if you still need it. The signed record stays on the server.':
      'Itago ang code na {code} kung kailangan mo pa ito. Mananatili sa server ang signed record.',
  'This photo was not accepted. Removing it deletes it for good.':
      'Hindi tinanggap ang photo na ito. Kapag inalis, tuluyan na itong mabubura.',
  'Remove': 'Alisin',
  'Show QR code': 'Ipakita ang QR code',
  'Share photo': 'I-share ang photo',
  'Save photo': 'I-save ang photo',
  'Photo saved.': 'Na-save na ang photo.',
  'Signed photo {code}. Check it at {link}': 'Signed photo {code}. I-check ito sa {link}',
  'The photo could not be shared or saved. Check free storage and try again.':
      'Hindi na-share o na-save ang photo. I-check kung may bakante pang storage at subukan ulit.',
  'Before you share a photo': 'Bago ka mag-share ng photo',
  'Look for faces, license plates and house numbers. The app does not blur them, and an edited copy '
          'is no longer an exact match.':
      'Tingnan kung may mukha, plaka ng sasakyan o numero ng bahay. Hindi ito bina-blur ng app, at hindi na eksaktong '
      'tugma ang kopyang na-edit.',
  'Anyone who gets the photo can look up the day, the approximate place and the distance from the '
          'project, and may connect them with you.':
      'Makikita ng sinumang makakuha ng photo ang araw, ang tinatayang lugar at ang layo nito sa project, at puwede '
      'nila itong iugnay sa iyo.',
  'Many chat apps compress photos. To keep an exact match, save the photo and send it as a file or '
          'document.':
      'Maraming chat app ang nagko-compress ng photo. Para manatiling eksaktong tugma, i-save ang photo at ipadala '
      'ito bilang file o document.',
  'Continue': 'Magpatuloy',
  'Sent photos stay in this app until you delete them. Removing the app deletes them too.':
      'Mananatili sa app na ito ang mga naipadalang photo hanggang burahin mo. Mabubura rin ang mga ito kapag inalis '
      'mo ang app.',
  'Delete or remove': 'Burahin o alisin',
  'Delete photo, keep code': 'Burahin ang photo, panatilihin ang code',
  'Delete this photo?': 'Burahin ang photo na ito?',
  'Delete all sent photos': 'Burahin ang lahat ng naipadalang photo',
  'Delete all sent photos?': 'Burahin ang lahat ng naipadalang photo?',
  'The code stays here. Unless you saved or shared a copy, the photo is lost for good, because the server '
          'does not keep photos.':
      'Mananatili rito ang code. Kung wala kang na-save o na-share na kopya, tuluyan nang mawawala ang photo, dahil '
      'hindi nagtatago ng photo ang server.',
  'The photo could not be deleted. Try again.': 'Hindi nabura ang photo. Subukan ulit.',
  'Delete': 'Burahin',
  'The photo in this app is deleted too.': 'Mabubura rin ang photo sa app na ito.',
  'Copy link': 'Kopyahin ang link',
  'Link copied.': 'Nakopya na ang link.',
  'QR code for {code}': 'QR code para sa {code}',
  'Close': 'Isara',

  'Choose project': 'Piliin ang project',
  'This contract covers several projects. Choose the one you photographed.':
      'Maraming project ang sakop ng contract na ito. Piliin ang kinunan mo ng photo.',
  'Map images come from OpenStreetMap, which can tell roughly which area you are viewing. '
          'This phone keeps the last list of projects near you, and map images you viewed, for use without a '
          'connection.':
      'Galing sa OpenStreetMap ang mga larawan ng mapa, kaya malalaman nito kung anong lugar, humigit-kumulang, '
      'ang tinitingnan mo. Itinatago ng phone na ito ang huling listahan ng mga project na malapit sa iyo, '
      'at ang mga larawan ng mapa na tiningnan mo, para magamit kahit walang connection.',

  // Nearby
  'An independent tool, not an official government portal.':
      'Independent na tool ito, hindi opisyal na portal ng gobyerno.',
  'Nearby': 'Malapit',
  'Camera': 'Camera',
  'My photos': 'Mga photo ko',
  'Search projects': 'Maghanap ng project',
  'Filters': 'Mga filter',
  'Region': 'Rehiyon',
  'Province': 'Probinsya',
  'Project type': 'Uri ng project',
  'All': 'Lahat',
  'Not stated': 'Hindi nakasaad',
  'Only projects without signed photos': 'Mga project lang na wala pang signed photos',
  'Show projects': 'Ipakita ang mga project',
  'Clear filters': 'Alisin ang mga filter',
  'The filters need a connection to the server.': 'Kailangan ng connection sa server para sa mga filter.',
  'Use my location': 'Gamitin ang location ko',
  'Your location is sent rounded to about 1 km, only to find projects near you.':
      'Ipapadala ang location mo na naka-round sa mga 1 km, para lang mahanap ang mga project na malapit sa iyo.',
  'Location is not allowed. You can still search and browse the map.':
      'Hindi pinayagan ang location. Puwede ka pa ring maghanap at tumingin sa mapa.',
  'Location is turned off on this phone.': 'Naka-off ang location sa phone na ito.',
  'Your location could not be found. Try again in the open.':
      'Hindi nahanap ang location mo. Subukan ulit sa lugar na walang harang.',
  'You are here': 'Nandito ka',
  'Loading projects…': 'Nilo-load ang mga project…',
  'The projects could not be loaded. Check your connection.':
      'Hindi na-load ang mga project. I-check ang connection mo.',
  'No connection. These are the projects saved on {date}.':
      'Walang connection. Ito ang mga project na na-save noong {date}.',
  'No project matches.': 'Walang tumugmang project.',
  'More projects match. Type more words to find yours.':
      'May iba pang tumutugmang project. Mag-type pa ng mga salita para mahanap ang sa iyo.',
  'The map could not be loaded. Check your connection.': 'Hindi na-load ang mapa. I-check ang connection mo.',
  'Try again': 'Subukan ulit',
  'Clear search and filters': 'Alisin ang search at mga filter',
  'Show or hide the list': 'Ipakita o itago ang listahan',
  'Show more': 'Magpakita pa',
  '{n} project': '{n} project',
  '{n} projects': '{n} projects',
  'nearest first': 'pinakamalapit muna',
  '{distance} away': '{distance} ang layo',
  '{n} projects. Zoom in.': '{n} projects. Palakihin ang mapa.',
  '{n} projects at this point': '{n} projects sa puntong ito',
  'Several projects are at this point': 'Ilang project ang nasa puntong ito',
  'Has signed photos': 'May signed photos',
  'No signed photos yet': 'Wala pang signed photos',
  '{n} signed photo': '{n} signed photo',
  '{n} signed photos': '{n} signed photos',
  'Contract ID {id}': 'Contract ID {id}',
  'Project code {id}': 'Project code {id}',
  'Location doubtful': 'Kaduda-duda ang location',
  'No usable location': 'Walang magagamit na location',
  'You can send a photo, but it will not count toward a public status.':
      'Puwede kang magpadala ng photo, pero hindi ito mabibilang sa public status.',
  'The recorded location is copied from the source and may be wrong.':
      'Kinopya mula sa source ang naka-record na location, at puwedeng mali ito.',
  'These records are copied from public sources and may be wrong or out of date. '
          'A listing does not show that the work was done.':
      'Kinopya ang mga record na ito mula sa public sources, at puwedeng may mali o luma na. '
      'Kahit nasa listahan ang project, hindi ibig sabihin na nagawa na ito.',

  // Camera
  'This phone has no rear camera.': 'Walang camera sa likod ang phone na ito.',
  'Allow camera access for this app in your phone settings.':
      'Payagan ang app na ito na gumamit ng camera sa settings ng phone mo.',
  'The camera or location could not start. Go back and try again.':
      'Hindi nabuksan ang camera o location. Bumalik at subukan ulit.',
  'Turn on location, then come back here.': 'I-on ang location, tapos bumalik dito.',
  'Allow precise location access for this app in your phone settings.':
      'Payagan ang app na ito na gumamit ng precise location sa settings ng phone mo.',
  'Location stopped working. Check that it is turned on.': 'Tumigil ang location. I-check kung naka-on ito.',
  'Finding your location…': 'Hinahanap ang location mo…',
  'Location is accurate to {accuracy} m. It needs {limit} m or better. Move into the open and wait.':
      '{accuracy} m ang accuracy ng location. Kailangan ay {limit} m o mas mababa. '
      'Pumunta sa lugar na walang harang at maghintay.',
  'Location is accurate to {accuracy} m.': '{accuracy} m ang accuracy ng location.',
  'The photo could not be taken. Go back and try again.': 'Hindi nakunan ang photo. Bumalik at subukan ulit.',
  'The photo could not be signed and saved. Check free storage and try again.':
      'Hindi na-sign at na-save ang photo. I-check kung may bakante pang storage at subukan ulit.',
  'This phone is reporting a simulated location. The capture will be labeled.':
      'Simulated na location ang ibinibigay ng phone na ito. Lalagyan ng label ang capture.',
  'No connection to the server. This will be an offline capture, which is lower trust.':
      'Walang connection sa server. Magiging offline capture ito, na mas mababa ang tiwala.',
  'Take photo': 'Kunan ng photo',
  'Are you at {project}?': 'Nasa {project} ka ba?',
  'Yes': 'Oo',
  'Choose another': 'Pumili ng iba',
  'Several projects are here.': 'Maraming project dito.',
  'No project chosen': 'Walang napiling project',
  'Change': 'Palitan',
  'Choose': 'Piliin',
  'Continue without a project': 'Magpatuloy nang walang project',
  'The project changed after the photo was taken. Retake the photo, or send this one as an offline '
          'capture, which is lower trust.':
      'Pinalitan ang project matapos kunan ang photo. Kunan ulit ang photo, o ipadala ito bilang offline capture, '
      'na mas mababa ang tiwala.',
  'The photo file is damaged. Retake the photo.': 'Sira ang file ng photo. Kunan ulit ang photo.',
  'Retake the photo if it shows faces or license plates.':
      'Kunan ulit ang photo kung may makikitang mukha o plaka ng sasakyan.',
  'What did you see? (optional)': 'Ano ang nakita mo? (optional)',
  'The project matches its record': 'Tugma ang project sa record nito',
  'I found no project here': 'Wala akong nakitang project dito',
  'The work appears substandard': 'Mukhang kulang sa kalidad ang gawa',
  'Sign and send': 'I-sign at ipadala',
  'Retake': 'Kunan ulit',

  // Why a capture was not accepted
  'The photo is no longer on this phone.': 'Wala na sa phone na ito ang photo.',
  'The server did not accept this capture. The app may need an update.':
      'Hindi tinanggap ng server ang capture na ito. Baka kailangang i-update ang app.',
  'No cached project has this contract ID.': 'Walang project sa listahan na may ganitong contract ID.',
  'This contract covers several projects. Use the project code instead.':
      'Maraming project ang sakop ng contract na ito. Gamitin ang project code.',
  'Capture time is too long ago. Check the phone\'s date.': 'Masyadong luma ang oras ng capture. Tingnan ang petsa ng phone.',
  'Too many phone checks from your network today. Try again tomorrow.': 'Masyadong maraming phone check mula sa network mo ngayong araw. Subukan ulit bukas.',
  'Many photos are being checked. Try again in a minute.': 'Maraming photo ang sinusuri ngayon. Subukan ulit pagkalipas ng isang minuto.',
  'The server is busy. Try again in a minute.': 'Abala ang server. Subukan ulit pagkalipas ng isang minuto.',
  'GPS accuracy must be 50 m or better.': 'Dapat ay 50 m o mas mababa ang GPS accuracy.',
  'Capture time is in the future.': 'Mas huli sa kasalukuyang oras ang oras ng capture. I-check ang oras ng phone mo.',
  'Capture time is before the nonce was issued.':
      'Mas maaga ang oras ng capture kaysa sa server check. I-check ang oras ng phone mo.',
  'Image does not match the hash in the manifest.': 'Hindi tugma ang photo sa hash na nasa manifest.',
  'Device attestation failed.': 'Hindi pumasa sa integrity check ang phone o app.',
  'Nonce is unknown, expired, already used, or for another device or project.':
      'Hindi kilala, expired o nagamit na ang nonce, o para ito sa ibang phone o project.',
  'Image file is too large.': 'Masyadong malaki ang image file.',
  'Image has too many pixels.': 'Masyadong malaki ang sukat ng image (sobra sa pixels).',
  'File is not a readable JPEG, PNG or WebP image.': 'Hindi mabasa ang file bilang JPEG, PNG o WebP na image.',
  'Manifest is too long.': 'Masyadong mahaba ang manifest.',
  'Manifest is not valid JSON or has an invalid date.': 'Hindi valid na JSON ang manifest, o may maling petsa ito.',
  'Manifest is not in canonical JSON form.': 'Wala sa canonical JSON na anyo ang manifest.',
  'A report needs a contract_id.': 'Kailangan ng report ang contract_id.',
  'Signature or public key could not be decoded.': 'Hindi ma-decode ang signature o public key.',
  'Public key must be ECDSA P-256.': 'Dapat ay ECDSA P-256 ang public key.',
  'device_id_hash does not match the public key.': 'Hindi tugma ang device_id_hash sa public key.',
  'Signature does not match the manifest.': 'Hindi tugma ang signature sa manifest.',
};
