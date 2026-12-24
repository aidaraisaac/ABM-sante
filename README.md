# Accès aux soins à Ouagadougou : modèle à base d'agents sous GAMA

Projet individuel du cours d'IA agentique, École Polytechnique de Ouagadougou, décembre 2026.
Auteur : BANDE Aïdara Isaac.

## Question de recherche

Comment la saturation des centres de santé de Ouagadougou évolue-t-elle quand la demande de consultations augmente, selon la règle de choix du centre par les patients et la localisation des centres ? Un centre supplémentaire réduit-il le nombre de patients non pris en charge ?

Le modèle est décrit selon le protocole **ODD+D** (voir le dossier `rapport/`). Il sert à comprendre le système et à comparer des scénarios. Il ne prédit pas de nombres de patients réels : les capacités des centres sont des hypothèses et la demande de base est calibrée.

## Le modèle en bref

- **Entités** : 1 212 zones résidentielles (hexagones de 400 m, 2 926 412 habitants), 105 centres de santé, et des patients créés chaque heure d'ouverture.
- **Pas de temps** : 1 heure. Une simulation dure 7 jours (168 cycles). Consultations de 8 h à 16 h.
- **Règles de choix** : règle A (centre le plus proche) ou règle B (parmi les 3 plus proches, celui qui minimise trajet + attente estimée).
- **Capacité** : fixée par type de centre (nombre de postes de consultation, 3 patients par heure et par poste).
- **Sorties** : patients servis, abandons, patients non servis, attente moyenne, distance moyenne, par simulation et par centre.

## Structure du dossier

```
projet_abm_sante/
├── data/
│   ├── raw/         données d'origine (jamais modifiées)
│   ├── clean/       centres et hexagones nettoyés pour Ouagadougou
│   └── results/     sorties des simulations GAMA (CSV)
├── notebooks/
│   ├── 01_exploration_donnees.ipynb    centres de santé : qualité et nettoyage
│   ├── 02_population.ipynb             hexagones de population
│   └── 03_analyse_scenarios.ipynb      analyse des simulations
├── gaml/
│   └── acces_soins/                    projet GAMA (models, includes, results)
├── rapport/                            description ODD+D
├── requirements.txt
└── README.md
```

## Données d'entrée

| Fichier | Source | Licence |
|---|---|---|
| Établissements de santé (OpenStreetMap, export « Burkina Faso Healthsites ») | Humanitarian Data Exchange (HDX) | ODbL (OpenStreetMap) 
| Population sur hexagones de 400 m (« Burkina Faso: Population Density for 400m H3 Hexagons ») | Kontur, via HDX 

Les données brutes ne sont pas toutes incluses dans ce dépôt : les liens de téléchargement sont donnés ci-dessus. Les fichiers nettoyés (`data/clean/`) suffisent pour relancer le modèle.

Principaux choix de nettoyage (détail dans le notebook 01 et dans l'ODD) : exclusion des pharmacies, des services internes d'un hôpital, des lieux non médicaux mal étiquetés et des entrées sans nom ; centre de chaque contour de bâtiment utilisé comme position ; fusion des doublons (même nom à moins de 50 m). Résultat : 105 centres dans le rectangle de Ouagadougou.

## Comment reproduire les résultats

1. **Environnement Python** (Python 3) :
   ```
   python -m venv .venv
   .venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   ```
2. **Préparation des données** : exécuter les notebooks `01_exploration_donnees.ipynb` puis `02_population.ipynb` (Restart puis Run All). Ils produisent les fichiers de `data/clean/`.
3. **Modèle GAMA**  : importer le dossier `gaml/acces_soins` dans GAMA. Vérifier que `includes/` contient `centres_ouaga.*` et `hexagones_ouaga.*`. Ouvrir `models/modele_soins.gaml`.
   - Expérience `lancer` : simulation avec interface graphique (paramètres : facteur de demande, règle de choix, aménagement, utilisation cible).
   - Expériences en lot (écrivent des CSV dans `results/`) : `calibrage` (15 simulations), `scenarios` (80 simulations), `amenagements` (30 simulations).
4. **Analyse** : copier les CSV de `results/` dans `data/results/` et exécuter `03_analyse_scenarios.ipynb`.

Les fichiers de résultats n'ont pas d'en-tête. L'ordre des colonnes est donné dans le notebook 03 et dans l'action `sauvegarder_resultats` du modèle.
Fichiers produits dans `results/` : `calibrage_resume.csv` (calibrage), `resume.csv` et `centres.csv` (expérience `scenarios`), `h3_resume.csv` et `h3_centres.csv` (expérience `amenagements`).
 Les résultats dépendent de la graine aléatoire (chaque lot utilise 10 réplicats avec des graines communes entre scénarios).

## Scénarios et résultats principaux

Les scénarios comparent des niveaux de demande (×1, ×1,5, ×2, ×3 la demande de base, calibrée à 25 % de la capacité totale) et deux règles de choix. Moyennes sur 10 réplicats :

| Demande | Règle | Patients servis | Non pris en charge (abandons + non servis) | Distance moyenne |
|---|---|---|---|---|
| ×1 | A | 89,4 % | 10,6 % | 1,69 km |
| ×1 | B | 97,2 % | 2,8 % | 1,92 km |
| ×2 | A | 71,2 % | 28,9 % | 1,70 km |
| ×2 | B | 86,9 % | 13,1 % | 2,23 km |
| ×3 | A | 58,7 % | 41,3 % | 1,70 km |
| ×3 | B | 73,2 % | 26,8 % | 2,32 km |

Principaux enseignements :
- Même à la demande de base, environ 10 % des patients ne sont pas pris en charge avec la règle A, alors que la demande ne représente que 25 % de la capacité totale : la saturation est locale.
- La règle B (tenir compte des files) améliore la prise en charge à tous les niveaux de demande, mais allonge les trajets (+14 % à +36 %).
- À capacité ajoutée égale (demande ×2, règle A), 5 nouveaux centres placés dans les zones les plus saturées servent 77,6 % des patients, contre 72,7 % pour une hausse uniforme de la capacité et 71,2 % sans aménagement.
- Environ 10 % des centres n'ont servi aucun patient, quelle que soit la règle : la demande se concentre sur une partie des centres.