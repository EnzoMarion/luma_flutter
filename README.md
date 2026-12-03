# Luma — application Flutter

Application de commande d'un panneau LED 32 × 8 piloté par un ESP32 en Bluetooth Low Energy (BLE). Elle reconnaît l'ancien panneau MAX7219 rouge et le nouveau panneau RGB WS2812B. Le même code Flutter sert à Android, iOS et à la démonstration Web.

## Fonctionnalités

- Recherche et connexion BLE, avec un mode démonstration sans panneau.
- Après une coupure BLE, trois tentatives de reconnexion espacées sont effectuées ; un bouton permet aussi de réessayer immédiatement. Une déconnexion volontaire annule ces tentatives.
- Messages fixes ou défilants, réglage de la vitesse et de la luminosité, pictogrammes, dessin, favoris et aperçu 32 × 8 pixels.
- Le panneau RGB reçoit les six couleurs de l'aperçu et une luminosité réglable de 0 à 100 % par pas de 1 % ; le MAX7219 conserve son réglage sur 16 niveaux.
- Alphabets latin, cyrillique, grec, hébreu, japonais et coréen dans les réglages. Un favori dans un autre alphabet peut être envoyé sans changer le réglage choisi.
- Clavier natif du téléphone. Sa langue dépend des claviers installés par l'utilisateur ; l'application ne peut pas forcer l'installation ni le changement de langue sur Android ou iOS.
- Activités complémentaires dans `lib/activities.dart` : commandes programmées, météo, connexion OBD, visualisation audio et transcription vocale française sur le panneau. Leur disponibilité dépend du firmware et de la plateforme.
- État de connexion annoncé aux lecteurs d'écran, noms des couleurs prononçables et commandes tactiles principales d'au moins 48 pixels logiques.

L'écran physique n'a que 8 lignes. Les caractères non latins complexes sont convertis en pixels sur le téléphone ; leur lisibilité varie selon le glyphe et la matrice.

## Démonstration Web pour la classe

Ouvrir [Luma Web](https://enzomarion.github.io/luma_flutter/) dans Chrome ou Edge sur un ordinateur équipé du Bluetooth. Le site ouvre d'abord un panneau RGB simulé. Pour utiliser le vrai ESP32, allumer le panneau, ouvrir l'onglet **Panneau**, puis cliquer sur **Connecter un vrai panneau Bluetooth** et sélectionner **Luma ESP32-C3** dans la fenêtre du navigateur. Les messages, favoris, icônes, dessins, réglages et activités utilisent les mêmes écrans et le même protocole que l'application mobile. Le site accepte uniquement l'alphabet latin.

La connexion Web Bluetooth demande une page HTTPS (GitHub Pages l'est), un navigateur compatible et une action explicite de l'utilisateur. Si le panneau n'est pas disponible, la démonstration reste utilisable. La connexion à un vrai ESP32 doit encore être validée sur place avec le matériel.

La météo est demandée au service Open-Meteo. Le compte-tours et le visualiseur audio sont animés localement pour la présentation. La transcription utilise la reconnaissance vocale du navigateur lorsqu'elle est disponible et que l'utilisateur autorise le microphone ; le site doit être ouvert en HTTPS. Les messages programmés et les autres commandes sont simulés sur le site. Les favoris restent dans le stockage local du navigateur.

Pour tester en local : `flutter run -d chrome`. À chaque mise à jour de `master`, le workflow `.github/workflows/publish-web.yml` vérifie les tests et publie le site sur GitHub Pages.

## Lancer sur Android

Installez Flutter et Android Studio, branchez un téléphone avec le débogage USB autorisé, puis ouvrez le dossier contenant `pubspec.yaml` :

```powershell
flutter doctor
flutter pub get
flutter devices
flutter run
```

Pour produire un APK de test : `flutter build apk --debug`. Les avertissements relatifs au Kotlin Gradle Plugin proviennent de dépendances actuelles et ne bloquent pas forcément la compilation.

## Lancer sur iOS

Sur un Mac équipé de Flutter, Xcode et CocoaPods :

```sh
flutter pub get
flutter run
```

Configurez l'équipe de signature dans Xcode et utilisez un iPhone pour tester le BLE et la reconnaissance vocale. La partie iOS n'a pas été compilée ni testée dans l'environnement Windows de ce dépôt. La transcription privilégie la reconnaissance locale en français ; sur Android, elle utilise le service vocal du téléphone si le service local se déconnecte, ce qui peut nécessiter Internet. Le visualiseur audio utilise toujours un canal natif propre à Android et nécessite une implémentation iOS avant usage.

## Code

| Chemin | Rôle |
|---|---|
| `lib/main.dart` | Écrans et navigation |
| `lib/controller.dart` | État, connexion et favoris |
| `lib/protocol.dart` | Paquets BLE, glyphes et validation des messages |
| `lib/raster_font.dart` | Conversion des écritures complexes en colonnes LED |
| `lib/ble_transport.dart` | Transport BLE réel |
| `lib/transport.dart` | Interface de transport et démonstration |
| `lib/pixel_preview.dart` | Aperçu de la matrice |
| `lib/drawing_editor.dart` | Éditeur de dessin |
| `lib/activities.dart` | Activités complémentaires |
| `test/` | Tests du protocole, du contrôleur et de l'interface |

Le code Bluetooth reconnaît le service `7A2F0007-CB86-4B6D-8F78-38D24B9E1940` (ancien MAX7219) et le service `7A2F0008-CB86-4B6D-8F78-38D24B9E1940` (nouveau RGB), avec la même caractéristique d'écriture `7A2F0002-CB86-4B6D-8F78-38D24B9E1940`. Le type est vérifié par la découverte GATT après connexion. Le profil RGB utilise les commandes du [firmware Arduino de l'équipe](https://github.com/JeremDevX/luma-arduino). Une écriture BLE réussie confirme le transfert GATT, pas l'affichage effectif sur les LED : le firmware n'expose pas de confirmation applicative. Le sketch local `firmware/Luma_ESP32_C3.ino` est un ancien essai avec un autre UUID de service ; il n'est pas inclus dans cette mise à jour.

Voir [VALIDATION.md](VALIDATION.md) pour les vérifications et les limites connues.
