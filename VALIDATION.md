# Validation

Mise à jour du 3 décembre 2026.

- La démo Web reprend directement l'application Flutter mobile dans un panneau RGB simulé, avec le latin comme seul alphabet. Le navigateur a été vérifié pour la saisie et l'envoi simulé d'un message, les réglages, le compte-tours animé, le visualiseur, la météo Open-Meteo et le démarrage puis l'arrêt de la reconnaissance vocale.
- Le mode Web propose maintenant une connexion Web Bluetooth à l'ESP32 Luma. Le code reprend les UUID du firmware Arduino et les paquets de la version mobile. La compilation Web passe, mais la connexion et l'affichage sur un vrai panneau restent à valider avec le matériel. En démonstration, aucun paquet n'est envoyé. Le bouton de transcription Web démarre et arrête le service vocal du navigateur ; la capture d'une phrase réelle dépend de l'autorisation du microphone.

- Les tests Flutter couvrent désormais la reconnexion après coupure, sa limite de trois essais, l'annulation après déconnexion volontaire, ainsi que les libellés et dimensions des touches de couleur.
- Les tests du protocole vérifient les commandes distinctes du MAX7219 et du WS2812B RGB, la couleur, la luminosité et la capacité de défilement du nouveau firmware.
- `flutter test` : 17 tests réussis. `flutter build apk --debug` : APK Android compilé avec succès après l'ajout de la transcription vocale.
- Le réglage RGB transmet maintenant la valeur exacte de 0 à 100 % ; les anciens réglages enregistrés sont convertis lors du chargement. La transcription française découpe les mots en lots de 55 caractères pour le défilement BLE.
- La connexion et le rendu du nouveau panneau RGB doivent encore être essayés avec le matériel ; la compilation seule ne valide pas l'ordre physique des LED.
- Le comportement BLE réel après coupure et l'annonce TalkBack/VoiceOver restent à vérifier sur téléphone avec le panneau ; les tests utilisent un transport simulé.
- `flutter analyze lib test` ne relève aucune erreur dans les sources de l'application. Il reste 22 remarques de style ou avertissements. L'analyse globale échoue sur des tests incompatibles du code tiers dans `vendor/reactive_ble_mobile`.
- L'application Android a été compilée et lancée sur le téléphone Xiaomi de développement lors des itérations précédentes.
- Le présent changement regroupe les modifications Flutter locales et actualise la documentation pour leur publication. Les essais physiques du panneau et la validation des écritures non latines sur chaque matrice restent à faire avec l'ESP32.
- La compilation iOS et les fonctions natives spécifiques à iOS ne sont pas validées : ce travail requiert un Mac avec Xcode et un iPhone. Un Podfile CocoaPods et les déclarations de permissions microphone et reconnaissance vocale ont été ajoutés.
- La transcription dépend de la reconnaissance vocale disponible sur le téléphone. Elle demande le traitement local en français, mais les sessions sont courtes et redémarrent automatiquement ; il peut y avoir une interruption entre deux sessions. Le résultat réel sur Android et iOS doit être vérifié avec le panneau.
- Sur le Xiaomi 13T Pro, un essai en mode démonstration a révélé `error_server_disconnected` après la première session locale. L'app attend désormais la fin de session avant de relancer l'écoute et bascule sur le service vocal du téléphone si le service local se déconnecte. Le nouvel essai sur le Xiaomi a confirmé la bascule, la reconnaissance de plusieurs phrases et la poursuite de l'écoute sur plusieurs cycles. Le retour à l'accueil du téléphone a arrêté le microphone, puis Luma est restée ouverte avec le bouton « Démarrer la transcription ». L'envoi sur le panneau physique reste à tester avec l'ESP32 connecté.
- Les claviers sont ceux du système. Le choix d'alphabet dans l'app n'installe ni ne sélectionne automatiquement une langue de clavier.
- Les glyphes hébreux, japonais et coréens sont rasterisés dans la hauteur de 8 pixels du panneau ; certains peuvent être difficiles à distinguer. L'arabe a été retiré car il était illisible sur cette matrice.
- Le firmware présent sur le panneau doit employer les UUID et le protocole décrits dans `lib/protocol.dart`. Le sketch d'essai local dont l'UUID est différent n'est pas publié avec l'application.
