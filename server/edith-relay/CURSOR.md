# Édith 4 • Mission Cursor sur llm-server

Exécuter sur le serveur Linux uniquement, dans un répertoire de travail distinct de la production. Vérifier hostname, utilisateur, commit et origine Kn0xyc/OpenVision branche codex/edith-v3. Utiliser server/edith-relay comme répertoire courant. Exécuter jusqu’aux tests et remettre un bilan factuel. N’afficher aucun secret.

## Périmètre

Préserver Qwen, les leases GPU, Guardian, Brain NOC, FieldOps et les autres services. Ne pas modifier le modèle, les droits des conteneurs, les clés, la configuration Funnel ou les données existantes. Vérifier la version active du relais 8643 et le contrat de production avant toute bascule. En cas de divergence avec le relais 3.1, travailler sur une instance isolée et ne pas écraser les évolutions locales. Ne pas lancer deux instances sur le même état. Conserver un retour arrière du binaire, de l’unité et de l’état chiffré. L’ancienne version de l’app doit toujours pouvoir utiliser les fonctions 3.1.

## Voix et relais

1. Contrôler espace disque, mémoire et disponibilité du port local 18645. Prévoir Python 3 avec venv et roues Linux amd64 disponibles, curl, Go 1.22 ou ultérieur. Ne pas purger les caches ou sauvegardes. Vérifier les scripts et lancer go vet ./..., go test -race ./... et bash -n sur chaque script. Construire avec CGO_ENABLED=0 GOARCH=amd64 go build -trimpath -o edith-relay . puis sha256sum edith-relay > edith-relay.sha256.
2. Examiner prepare-voice.sh puis l’exécuter via sudo bash prepare-voice.sh pour une première installation. Il installe Piper 1.4.2 (CPU), vérifie les empreintes des fichiers SIWIS et crée edith-voice.service sur 127.0.0.1:18645. Si déjà installé, comparer la version et tester sans réinstaller. Contrôler que seul le loopback écoute. Mesurer la latence à chaud. Exécuter EDITH_TEST_PIPER=1 go test -count=1 -run TestPiperIntegration -v .
3. Valider le candidat sur un port local libre avec des identifiants de test et un état temporaire distinct avant la migration. Pour le binaire de production, conserver 127.0.0.1:8643 et Hermes sur 8642. Vérifier la compatibilité des secrets systemd, de la mémoire, des missions et de l’accès au port voix. En l’absence de divergence et après sauvegarde, lancer sudo bash upgrade.sh. Le script restaure le binaire et l’unité sur erreur de ses tests. Si un contrôle complémentaire échoue, restaurer depuis les sauvegardes, daemon-reload puis redémarrer uniquement edith-relay et revalider. Ne pas arrêter un service de voix préexistant.
4. Vérifier via le relais /v1/capabilities, /v1/chat/completions, /v1/edith/missions et /v1/edith/memory avec données de test supprimées ensuite. Vérifier refus 401 sans clé et absence de route admin. Pour la voix tester POST /v1/edith/speech avec Bearer mobile, Content-Type application/json, corps {"text":"Bonjour Édith","speed":1}. Attendre HTTP 200 audio/wav mono 22050 Hz. Mesurer trois essais. Ne pas consigner les requêtes. L’iPhone utilise le même domaine et la même clé mobile. Ne jamais exposer directement le port Piper.

## Connecteurs et profils Hermes

Dans une copie isolée compatible avec la version de Hermes réellement installée, inventorier les outils MCP et services déjà présents. Réutiliser SearXNG si disponible et autorisé. Préparer un profil lecture seule pour la recherche sourcée, un pour le diagnostic contradictoire et un pour les procédures terrain. Qualifier les outils avec des requêtes synthétiques. Ne pas autoriser shell libre, administration, lecture des secrets ou écriture externe. N'envoyer aucune donnée de production à un moteur de recherche. Garder les intégrations Microsoft 365, Omada, GLPI et domotique hors périmètre. Aucun changement de réseau ou de privilèges du Hermes de production. Rapporter séparément les outils réellement appelés, les profils en laboratoire et les blocages. Ne pas prétendre avoir testé l’iPhone.

## Attribution

Piper https://github.com/OHF-Voice/piper1-gpl • jeu de données SIWIS français CC BY 4.0, fiche https://huggingface.co/rhasspy/piper-voices/blob/main/fr/fr_FR/siwis/medium/MODEL_CARD
