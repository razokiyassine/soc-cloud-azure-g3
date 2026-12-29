# Démonstration — V1

La vidéo réalisée pour la version initiale présente le SOC Cloud à deux VM Linux, les 15 règles, le Workbook et les trois playbooks. Elle ne démontre pas les fonctionnalités ajoutées après cette livraison (V2).

**Vidéo : lien à ajouter après contrôle et publication de la vidéo V1.** Le fichier source n'était pas présent dans le dossier de travail lors de la préparation du dépôt. Ne pas annoncer une vidéo disponible tant qu'un lien fonctionnel n'a pas été vérifié.

## Parcours de démonstration reproductible

1. Présenter le Resource Group, le VNet, les sous-réseaux et NSG.
2. Montrer les VM APP/TEST et les services K3s, application et base privée.
3. Vérifier le réseau (ports autorisés et port DB/API refusés) et l'accès au stockage via identité managée.
4. Présenter l'arrivée des journaux dans Log Analytics et les règles KQL de Sentinel.
5. Montrer les incidents de la campagne contrôlée, puis le Workbook.
6. Montrer les playbooks notification, tâche et confinement temporaire/restauration, en respectant le périmètre autorisé.

## Confidentialité

Avant publication, masquer dans toutes les images et séquences : adresses publiques, abonnements/tenant, noms de ressources globalement uniques, comptes et emails, clés et secrets, URLs signées, tokens, identifiants personnels, sorties Terraform sensibles. Vérifier également l'audio et les transitions. Publier une copie anonymisée, jamais la preuve brute. La vidéo peut être liée depuis GitHub après revue, ou jointe à une Release si sa taille respecte les limites de la plateforme.
