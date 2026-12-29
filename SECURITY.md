# Sécurité et périmètre

Ce dépôt contient exclusivement un laboratoire académique destiné à des systèmes autorisés. Les exemples de credentials présents dans des tests unitaires sont synthétiques et ne sont pas des identifiants Azure. Les scripts génèrent ou lisent les secrets de test localement ; ils ne doivent pas être imprimés ni versionnés.

Exclus : clés et certificats privés, fichiers `.tfvars` réels, états et plans Terraform, tokens OAuth, mots de passe, URLs de callback, IP publiques réelles, sauvegardes, captures et exports de journaux bruts. Le suffixe unique des noms de ressources a été remplacé par `00000000`. Les UUID de règles Sentinel et des policies intégrées sont des identifiants de définitions, pas des secrets.

Ne pas ajouter de droits sur un abonnement non autorisé, ni élargir les ACL pour résoudre un problème de connexion. Utiliser un compte et une configuration propres au laboratoire. Les événements sont contrôlés et ne constituent pas une preuve d'attaque réelle.

En cas d'exposition d'un secret, le révoquer/renouveler sans attendre ; supprimer un fichier par un nouveau commit ne suffit pas à retirer le contenu de l'historique. Avant chaque publication, revoir les fichiers ajoutés et l'intégralité des médias. Ne pas publier les anciens commits, les fichiers d'état ou la copie privée.
