model acces_soins

global {
    file shape_centres <- file("../includes/centres_ouaga.shp");
    file shape_zones <- file("../includes/hexagones_ouaga.shp");
    geometry shape <- envelope(shape_zones);

    // temps
    float step <- 1 #hour;
    int heure_ouverture <- 8;
    int heure_fermeture <- 16;
    int duree_simulation <- 168;        // cycles = 7 jours

    // capacités
    float duree_consult <- 20.0;
    map<string, int> postes_par_type <- [
        "CSPS"::2, "dispensaire"::1, "clinique_cabinet"::1,
        "centre_medical_maternite"::2, "CMA"::4, "hopital"::6, "CHU_CHR"::15
    ];
    float pop_max;

    // demande
    float utilisation_cible <- 0.25;
    float facteur_demande <- 1.0;
    float taux_consult;

    // comportement des patients
    string regle <- "A";                // A = plus proche, B = temps minimal
    float vitesse_kmh <- 20.0;
    int seuil_abandon <- 4;             // heures

    // mode lot
    bool mode_batch <- false;

    // NOUVEAU : aménagements testés pour l'hypothèse H3
    string amenagement <- "aucun";      // "aucun", "ajout" ou "uniforme"
    list<point> positions_nouveaux <- [{21203.8, 20680.8}, {6839.4, 12588.4}, {6521.2, 20493.7}, {2268.3, 17965.0}, {16665.7, 11453.6}];
    float mult_uniforme <- 1.0459;
    string prefixe <- "";               // préfixe des fichiers de résultats

    // temps
    int heure -> {cycle mod 24};
    int jour -> {int(cycle / 24) + 1};
    bool ouvert -> {heure >= heure_ouverture and heure < heure_fermeture};

    // compteurs
    int nb_crees_heure <- 0;
    int nb_crees_total <- 0;
    int nb_servis_total <- 0;
    int nb_abandons_total <- 0;
    int nb_non_servis_total <- 0;
    float somme_attente_total <- 0.0;
    float somme_distance_total <- 0.0;

    // indicateurs calculés
    int en_file -> {sum(centre collect length(each.file_attente))};
    float attente_moyenne -> {nb_servis_total > 0 ? somme_attente_total / nb_servis_total : 0.0};
    float distance_moyenne_km -> {nb_crees_total > 0 ? somme_distance_total / nb_crees_total / 1000.0 : 0.0};
    int bilan_conservation -> {nb_crees_total - (nb_servis_total + nb_abandons_total + nb_non_servis_total + length(patient))};

    init {
        create zone from: shape_zones with: [population::float(read("population"))];
        create centre from: shape_centres with: [nom::string(read("name")), type_centre::string(read("type"))];

        ask centre {
            postes <- postes_par_type[type_centre];
            capacite_h <- postes * 60.0 / duree_consult;
        }

        // NOUVEAU : la demande est calibrée sur l'offre de référence, avant tout aménagement
        float cap_jour <- sum(centre collect each.capacite_h) * (heure_fermeture - heure_ouverture);
        taux_consult <- utilisation_cible * cap_jour / sum(zone collect each.population);

        // NOUVEAU : aménagements
        if amenagement = "ajout" {
            loop pos over: positions_nouveaux {
                create centre with: [nom::"NOUVEAU", type_centre::"CSPS", location::pos] {
                    postes <- postes_par_type["CSPS"];
                    capacite_h <- postes * 60.0 / duree_consult;
                }
            }
        }
        if amenagement = "uniforme" {
            ask centre { capacite_h <- capacite_h * mult_uniforme; }
        }

        pop_max <- max(zone collect each.population);
        ask zone {
            intensite <- sqrt(population / pop_max);
            list<centre> tries <- centre sort_by (each.location distance_to location);
            candidats <- copy_between(tries, 0, 3);
        }

        write "Zones : " + length(zone) + " | Centres : " + length(centre) + " | Aménagement : " + amenagement;
        write "Taux de consultation (pour 1000 hab. par jour) : " + (taux_consult * 1000);
    }

    // ordre explicite des processus à chaque cycle (voir l'ODD)
    reflex tour {
        nb_crees_heure <- 0;
        if ouvert {
            ask zone { do generer_patients; }
        }
        ask patient where (each.etat = "en_route" and each.cycle_entree <= cycle) {
            do entrer_file;
        }
        if ouvert {
            ask shuffle(centre) { do servir; }
        }
        ask patient where (each.etat = "en_attente" and (cycle - each.cycle_entree) > seuil_abandon) {
            do abandonner;
        }
        if heure = heure_fermeture {
            ask centre { do fermer; }
            if !mode_batch {
                write "Jour " + jour + " | créés " + nb_crees_total + " | servis " + nb_servis_total
                    + " | abandons " + nb_abandons_total + " | non servis " + nb_non_servis_total;
            }
        }
        if cycle >= duree_simulation {
            if mode_batch {
                if cycle = duree_simulation { do sauvegarder_resultats; }
            } else {
                write "FIN : attente moyenne (h) " + attente_moyenne + " | distance moyenne (km) " + distance_moyenne_km;
                do pause;
            }
        }
    }

    // sauvegarde des résultats en CSV (sans en-tête)
    action sauvegarder_resultats {
        // résumé : une ligne par simulation (NOUVEAU : colonne amenagement en dernier)
        save [facteur_demande, regle, utilisation_cible, seed, nb_crees_total, nb_servis_total,
              nb_abandons_total, nb_non_servis_total, attente_moyenne, distance_moyenne_km, amenagement]
            to: "../results/" + prefixe + "resume.csv" format: "csv" rewrite: false header: false;

        // détail : une ligne par centre et par simulation
        ask centre {
            save [facteur_demande, regle, utilisation_cible, seed, index, type_centre, postes,
                  capacite_h, location.x, location.y, nb_servis, nb_abandons, nb_non_servis, somme_attente, amenagement]
                to: "../results/" + prefixe + "centres.csv" format: "csv" rewrite: false header: false;
        }
    }
}

species zone {
    float population;
    float intensite;
    list<centre> candidats;

    // SM1 : génération des patients
    action generer_patients {
        if population > 0 {
            float moyenne <- population * taux_consult * facteur_demande / (heure_fermeture - heure_ouverture);
            int n <- poisson(moyenne);
            if n > 0 {
                create patient number: n with: [zone_origine::self, location::location] {
                    do choisir_centre;
                    float d <- zone_origine.location distance_to centre_choisi.location;
                    cycle_entree <- cycle + int(d / (vitesse_kmh * 1000.0));
                    somme_distance_total <- somme_distance_total + d;
                }
                nb_crees_heure <- nb_crees_heure + n;
                nb_crees_total <- nb_crees_total + n;
            }
        }
    }

    aspect default {
        draw shape color: rgb(int(240 - 200 * intensite), int(240 - 150 * intensite), 255) border: #gray;
    }
}

species centre {
    string nom;
    string type_centre;
    int postes;
    float capacite_h;
    float credit <- 0.0;                 // NOUVEAU : consultations disponibles (garde la partie décimale)
    list<patient> file_attente <- [];
    int nb_servis <- 0;
    int nb_abandons <- 0;
    int nb_non_servis <- 0;
    float somme_attente <- 0.0;

    // SM4 : consultation, premiers arrivés premiers servis (NOUVEAU : avec crédit)
    action servir {
        credit <- credit + capacite_h;
        int n <- min(length(file_attente), int(credit));
        loop times: n {
            patient p <- first(file_attente);
            remove p from: file_attente;
            float a <- float(cycle - p.cycle_entree);
            nb_servis <- nb_servis + 1;
            somme_attente <- somme_attente + a;
            nb_servis_total <- nb_servis_total + 1;
            somme_attente_total <- somme_attente_total + a;
            ask p { do die; }
        }
        credit <- credit - n;
        if length(file_attente) = 0 { credit <- credit - int(credit); }
    }

    // SM5 : à la fermeture, ceux qui attendent encore sont « non servis »
    action fermer {
        loop p over: copy(file_attente) {
            nb_non_servis <- nb_non_servis + 1;
            nb_non_servis_total <- nb_non_servis_total + 1;
            ask p { do die; }
        }
        credit <- 0.0;                   // NOUVEAU
        file_attente <- [];
    }

    aspect default {
        float r <- length(file_attente) / capacite_h;
        rgb couleur <- r < 1 ? #green : (r < 4 ? #orange : #red);
        draw circle(100 + 8 * capacite_h) color: couleur border: #black;
    }
}

species patient {
    zone zone_origine;
    centre centre_choisi;
    string etat <- "en_route";
    int cycle_entree;

    // SM2 : choix du centre
    action choisir_centre {
        if regle = "A" {
            centre_choisi <- zone_origine.candidats[0];
        } else {
            centre_choisi <- zone_origine.candidats with_min_of (
                (zone_origine.location distance_to each.location) / (vitesse_kmh * 1000.0)
                + length(each.file_attente) / each.capacite_h
            );
        }
    }

    // SM3 : arrivée au centre
    action entrer_file {
        if ouvert {
            etat <- "en_attente";
            add self to: centre_choisi.file_attente;
            location <- centre_choisi.location + {rnd(-150.0, 150.0), rnd(-150.0, 150.0)};
        } else {
            centre_choisi.nb_non_servis <- centre_choisi.nb_non_servis + 1;
            nb_non_servis_total <- nb_non_servis_total + 1;
            do die;
        }
    }

    // SM5 : abandon
    action abandonner {
        remove self from: centre_choisi.file_attente;
        centre_choisi.nb_abandons <- centre_choisi.nb_abandons + 1;
        nb_abandons_total <- nb_abandons_total + 1;
        do die;
    }

    aspect default {
        draw circle(50) color: #black;
    }
          aspect liaison {
        if etat = "en_attente" {
            draw line([zone_origine.location, centre_choisi.location]) color: rgb(200, 0, 60, 130);
        }
    }
}

experiment lancer type: gui {
    parameter "Facteur de demande" var: facteur_demande min: 0.0 max: 3.0 category: "Scénario";
    parameter "Règle de choix" var: regle among: ["A", "B"] category: "Scénario";
    parameter "Aménagement" var: amenagement among: ["aucun", "ajout", "uniforme"] category: "Scénario";   // NOUVEAU
    parameter "Utilisation cible" var: utilisation_cible min: 0.1 max: 0.8 category: "Calibrage";

    output {
        monitor "Jour" value: jour;
        monitor "Heure" value: heure;
        monitor "Créés cette heure" value: nb_crees_heure;
        monitor "En attente" value: en_file;
        monitor "Servis" value: nb_servis_total;
        monitor "Abandons" value: nb_abandons_total;
        monitor "Non servis" value: nb_non_servis_total;
        monitor "Attente moyenne (h)" value: attente_moyenne;
        monitor "Distance moyenne (km)" value: distance_moyenne_km;
        monitor "Bilan (doit être 0)" value: bilan_conservation;
        monitor "Centres sans patient servi" value: length(centre where (each.nb_servis = 0));

        display carte type: 2d {
            species zone aspect: default;
            species patient aspect: liaison;    
            species patient aspect: default;
            species centre aspect: default;
        }

        display graphe type: 2d {
            chart "Demande et files d'attente" type: series {
                data "créés par heure" value: nb_crees_heure color: #blue;
                data "en attente" value: en_file color: #red;
            }
        }
    }
}

// calibrage de la demande de base (déjà exécuté : ne pas relancer sans renommer les CSV)
experiment calibrage type: batch repeat: 3 keep_seed: true until: (cycle > duree_simulation) {
    parameter "Utilisation cible" var: utilisation_cible among: [0.2, 0.3, 0.4, 0.5, 0.6];
    parameter "Facteur de demande" var: facteur_demande among: [1.0];
    parameter "Règle" var: regle among: ["A"];
    parameter "Mode batch" var: mode_batch among: [true];
    parameter "Préfixe" var: prefixe among: ["calibrage_"];
}

// comparaison des règles et des niveaux de demande (déjà exécuté)
experiment scenarios type: batch repeat: 10 keep_seed: true until: (cycle > duree_simulation) {
    parameter "Facteur de demande" var: facteur_demande among: [1.0, 1.5, 2.0, 3.0];
    parameter "Règle" var: regle among: ["A", "B"];
    parameter "Mode batch" var: mode_batch among: [true];
    parameter "Préfixe" var: prefixe among: ["scen_"];
}

// NOUVEAU : test de H3 (30 simulations)
experiment amenagements type: batch repeat: 10 keep_seed: true until: (cycle > duree_simulation) {
    parameter "Facteur de demande" var: facteur_demande among: [2.0];
    parameter "Règle" var: regle among: ["A"];
    parameter "Aménagement" var: amenagement among: ["aucun", "ajout", "uniforme"];
    parameter "Mode batch" var: mode_batch among: [true];
    parameter "Préfixe" var: prefixe among: ["h3_"];
}
