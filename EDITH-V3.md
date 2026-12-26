# Édith 3.0 • version de test

La branche codex/edith-v3 lance deux constructions GitHub Actions. L’IPA arm64 est non signée. Le relais est un paquet Linux x86_64 pour mettre à jour une installation existante. Aucune clé ne doit entrer dans Git ou dans le paquet. Le SDK Meta 1.2.0 est épinglé dans project.yml. Utiliser XcodeGen avant une compilation locale.

## Installation

1. Conserver l’IPA précédente. Vérifier la réussite des deux workflows et les empreintes des fichiers. Installer l’IPA par la procédure habituelle. Le même identifiant d’application peut remplacer la version précédente.
2. Sur le serveur, décompresser edith-relay-linux-amd64.tar.gz dans un répertoire vide et exécuter `sudo bash upgrade.sh` pendant une période sans requête. Le script sauvegarde l’ancien exécutable et vérifie l’accès authentifié en local. Il ne modifie ni les clés ni le tunnel. Si le test échoue, il remet l’ancien binaire.
3. Depuis l’iPhone hors Wi-Fi et sans VPN, conserver l’adresse HTTPS et la clé mobile du relais. Tester la connexion et une conversation. Une connexion réussie vérifie le relais. Seule une réponse du modèle valide la chaîne complète.

Le relais ne publie aucune API d’administration. Les missions utilisent les droits de l’agent Hermes déjà installé. Le texte des instructions ne limite pas techniquement ses outils. Réserver la clé à un utilisateur de confiance, restreindre les droits et les outils côté serveur. Ne pas confier de secret ou de mission irréversible au modèle. L’interruption du suivi ne garantit pas l’annulation des actions déjà engagées.

## Recette sur les lunettes

- Démarrer une session vocale standard. Utiliser la grille verte pour ouvrir l’espace Édith. Tester « État des lunettes », puis le retrait et la remise des lunettes en vidéo. Vérifier aussi le micro Bluetooth et la reprise après verrouillage.
- Dire « Lis ce document » sur un texte sans données sensibles. « Lis le code » lit les codes sans ouvrir les liens. La reconnaissance utilise Vision sur iPhone. La synthèse vocale dépend du moteur choisi et peut être distante.
- Dire « Retiens que les câbles sont dans le tiroir », « Mémorise cette image placard », puis « Retrouve en mémoire placard ». Vérifier après redémarrage et supprimer l’entrée. La mémoire locale est limitée à 100 entrées. Les compteurs facultatifs par période sont effacés en désactivant les suggestions.
- Activer les rapports et connecter ChatGPT. Dire « Commence une inspection », « Ajoute cette image au rapport » pour chaque vue, puis « Termine l’inspection ». Vérifier les vues avant de confirmer l’envoi. Contrôler le texte et les photos du PDF. Les vues en attente sont volatiles. « Annule l’inspection » les efface. La commande historique de rapport ChatGPT sur une seule image reste un envoi direct lorsque les rapports sont activés.
- Dire « Prépare une mission compare les avantages du cuivre et de la fibre ». Vérifier le texte et confirmer. Quitter puis rouvrir l’application. Les résultats restent deux heures en mémoire du relais, sans persistance après redémarrage du serveur. Deux missions peuvent travailler simultanément, avec un délai total maximal de dix minutes par mission. Les résultats récupérés restent sur l’iPhone jusqu’au retrait.
- Tester séparément la photo HD, l’invocation Meta au premier plan et les gestes. Ces fonctions expérimentales varient selon le matériel et le firmware. Aucun geste ne confirme une opération serveur. Les commandes locales passent par la reconnaissance vocale de l’app, hors conversations audio directes pilotées par un fournisseur distant.
- Les intégrations Microsoft 365, Maison et Supervision utilisent des raccourcis iOS existants, à renseigner dans le panneau. Le briefing consulte les calendriers iOS déjà autorisés. Aucune nouvelle connexion Graph, Omada ou domotique n’est provisionnée par la compilation.

Pour revenir à la version précédente du relais, réinstaller la sauvegarde signalée par le script à l’emplacement de l’exécutable, puis redémarrer edith-relay. Les clients précédents peuvent continuer à utiliser les routes de conversation et de vérification.
