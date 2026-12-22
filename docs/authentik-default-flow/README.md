# Login par mot de passe dans le flow Authentik par défaut

## Problème

Après la mise à jour du chart Authentik vers `2026.11` (image `2026.11.1`),
l'écran de connexion du flow `default-authentication-flow` a réaffiché le login
par mot de passe (champs d'identification).

## Cause

Le stage `default-authentication-identification` avait ses `user_fields`
sélectionnés (`username`, `email`) après la mise à jour. Ces champs ne doivent
pas être actifs sur ce stage pour le flow par défaut.

## Correctif

Le correctif a été appliqué manuellement dans l'interface Authentik
(**Admin interface → Flows and Stages → Stages →
`default-authentication-identification`**) : vider le champ **User fields**
(aucun champ sélectionné).

Le flow et le stage ne sont pas gérés par Terraform : `terraform/authentik/brand.tf`
pointe seulement le brand vers le flow par défaut. Le binding du stage mot de
passe reste présent dans `default-authentication-flow` ; le correctif porte
uniquement sur les `user_fields` du stage d'identification.

> À revérifier après chaque mise à jour d'Authentik : une mise à jour peut
> réinitialiser ou re-sélectionner les `user_fields`.

## Vérification

Dans l'interface Authentik, `User fields` doit être vide pour
`default-authentication-identification`. Côté base de données :

```bash
PW=$(kubectl -n authentik get secret postgresql-authentik-app \
  -o jsonpath='{.data.password}' | base64 -d)
kubectl -n authentik exec postgresql-authentik-1 -c postgres -- \
  env PGPASSWORD="$PW" psql -h 127.0.0.1 -U authentik -d authentik \
  -c "select st.user_fields
      from authentik_stages_identification_identificationstage st
      join authentik_flows_stage s on s.stage_uuid = st.stage_ptr_id
      where s.name = 'default-authentication-identification';"
```

Résultat attendu : `{}`.

Vérifier aussi dans une fenêtre de navigation privée que
`https://auth.etsmtl.club` ne propose plus l'identification par
nom d'utilisateur / mot de passe.
