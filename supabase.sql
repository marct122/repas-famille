-- =====================================================================
--  Repas en famille — base de données Supabase
--  À coller dans Supabase > SQL Editor > New query, puis « Run ».
--  Peut être ré-exécuté après une modification : les données sont gardées.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;

-- ---------------------------------------------------------------------
--  Tables
-- ---------------------------------------------------------------------
create table if not exists membres (
  id            text primary key,
  prenom        text not null,
  emoji         text not null default '🙂',
  couleur       text not null check (couleur in ('rose','bleu')),
  parent        boolean not null default false,
  priorite      int not null default 0,          -- choix du repas : la plus haute priorité l'emporte (Nadine)
  ordre         int not null default 0,
  pin_hash      text,
  echecs        int not null default 0,
  bloque_jusqua timestamptz,
  aime          text not null default '',
  naime_pas     text[] not null default '{}',
  allergies     text[] not null default '{}',
  sujet_ntfy    text not null default ('repas-' || replace(gen_random_uuid()::text, '-', ''))
);

create table if not exists sessions (
  jeton  uuid primary key default gen_random_uuid(),
  membre text not null references membres(id) on delete cascade,
  cree   timestamptz not null default now()
);

create table if not exists presences (
  jour       date not null,
  membre     text not null references membres(id) on delete cascade,
  souper     text check (souper in ('present','absent')),
  souper_maj timestamptz,
  souper_par text,
  lunch      text check (lunch in ('aucun','froid','chaud')),
  lunch_maj  timestamptz,
  lunch_par  text,
  primary key (jour, membre)
);

create table if not exists invites (
  id         uuid primary key default gen_random_uuid(),
  jour       date not null,
  nom        text not null,
  allergies  text[] not null default '{}',
  naime_pas  text[] not null default '{}',
  invite_par text not null references membres(id),
  cree       timestamptz not null default now()
);

create table if not exists suggestions (
  id          uuid primary key default gen_random_uuid(),
  jour        date not null,
  titre       text not null,
  ingredients text not null default '',
  propose_par text not null references membres(id),
  cree        timestamptz not null default now(),
  choisi      boolean not null default false,
  choisi_par  text references membres(id),
  choisi_le   timestamptz
);

-- Votes sur les suggestions : la clé (jour, membre) garantit un seul vote
-- par personne et par jour. Les votes suivent la suggestion et le membre.
create table if not exists votes (
  jour       date not null,
  membre     text not null references membres(id) on delete cascade,
  suggestion uuid not null references suggestions(id) on delete cascade,
  quand      timestamptz not null default now(),
  primary key (jour, membre)
);

-- Banque de repas de la famille. « cle » = le nom simplifié (sans majuscules, accents,
-- petits mots ni pluriel) : deux repas ne peuvent pas avoir la même clé (anti-doublon).
create table if not exists plats (
  id          uuid primary key default gen_random_uuid(),
  nom         text not null,
  cle         text not null,
  ingredients text not null default '',
  cree_par    text references membres(id) on delete set null,
  cree        timestamptz not null default now(),
  modifie_par text references membres(id) on delete set null,
  modifie_le  timestamptz not null default now()
);

-- Articles d'épicerie d'un repas de la banque (une ligne libre par article, dans l'ordre).
create table if not exists plat_articles (
  id    uuid primary key default gen_random_uuid(),
  plat  uuid not null references plats(id) on delete cascade,
  texte text not null,
  ordre int not null default 0
);

-- Chaque suggestion est rattachée à son repas de la banque (sert à la liste d'épicerie).
alter table suggestions add column if not exists plat uuid references plats(id) on delete set null;

create table if not exists journal (
  id     bigserial primary key,
  quand  timestamptz not null default now(),
  par    text,
  membre text,
  jour   date,
  texte  text not null
);

create table if not exists reglages (
  cle    text primary key,
  valeur text
);

create table if not exists horaires_souper (
  jour        date primary key,
  heure       time not null,
  modifie_par text references membres(id) on delete set null,
  modifie_le  timestamptz not null default now()
);

create table if not exists presence_maison (
  jour        date not null,
  membre      text not null references membres(id) on delete cascade,
  arrivee     time,
  depart      time,
  modifie_par text references membres(id) on delete set null,
  modifie_le  timestamptz not null default now(),
  primary key (jour, membre),
  check (arrivee is not null or depart is not null),
  check (arrivee is null or depart is null or arrivee <= depart)
);

-- Épicerie partagée (toute la famille voit la même liste).
-- Jours choisis en haut de la page Épicerie : les articles de leurs soupers décidés font partie de la liste.
create table if not exists epicerie_jours (
  jour  date primary key,
  par   text references membres(id) on delete set null,
  quand timestamptz not null default now()
);

-- Articles des repas cochés (dans le panier ou déjà à la maison). « cle » = l'article normalisé
-- par l'app (minuscules, sans accents). « jour » = le jour où il a été coché : le lendemain, il
-- n'est plus renvoyé à l'app et revient donc dans « À acheter ».
create table if not exists epicerie_coches (
  cle   text primary key,
  jour  date not null,
  par   text references membres(id) on delete set null,
  quand timestamptz not null default now()
);

-- Articles ajoutés à la main (sans lien avec un repas). Ils restent jusqu'à ce qu'on les efface,
-- ou jusqu'à « Épicerie terminée » s'ils sont cochés.
create table if not exists epicerie_ajouts (
  id         uuid primary key default gen_random_uuid(),
  texte      text not null,
  ajoute_par text references membres(id) on delete set null,
  ajoute_le  timestamptz not null default now(),
  coche      boolean not null default false,
  coche_par  text references membres(id) on delete set null,
  coche_le   timestamptz
);

-- Ordre de la liste choisi avec les flèches ▲ ▼ (partagé, retenu d'une semaine à l'autre).
-- « cle » = l'article normalisé (articles des repas) ou « ajout:<id> » (articles ajoutés à la main).
-- rang 0 = le plus haut. Un article absent de cette table n'a jamais été placé : l'app le met en haut.
create table if not exists epicerie_ordre (
  cle  text primary key,
  rang int not null
);

create index if not exists presences_jour on presences (jour);
create index if not exists invites_jour on invites (jour);
create index if not exists suggestions_jour on suggestions (jour);
create index if not exists votes_suggestion on votes (suggestion);
create unique index if not exists plats_cle on plats (cle);
create index if not exists plat_articles_plat on plat_articles (plat, ordre);
create index if not exists journal_quand on journal (quand desc);
create index if not exists presence_maison_jour on presence_maison (jour);

-- Aucun accès direct aux tables depuis Internet : tout passe par les
-- fonctions ci-dessous, qui vérifient la session (NIP).
alter table membres     enable row level security;
alter table sessions    enable row level security;
alter table presences   enable row level security;
alter table invites     enable row level security;
alter table suggestions enable row level security;
alter table votes       enable row level security;
alter table plats       enable row level security;
alter table plat_articles enable row level security;
alter table journal     enable row level security;
alter table reglages    enable row level security;
alter table horaires_souper enable row level security;
alter table presence_maison enable row level security;
alter table epicerie_jours  enable row level security;
alter table epicerie_coches enable row level security;
alter table epicerie_ajouts enable row level security;
alter table epicerie_ordre  enable row level security;

-- ---------------------------------------------------------------------
--  Données de départ (ne remplace rien si déjà présent)
-- ---------------------------------------------------------------------
insert into reglages (cle, valeur) values
  ('fuseau',        'America/Toronto'),
  ('heure_limite',  '11'),
  ('heure_rappel',  '10'),
  ('serveur_ntfy',  'https://ntfy.sh'),
  ('url_app',       ''),
  ('sujet_parents', 'repas-parents-' || replace(gen_random_uuid()::text, '-', ''))
on conflict (cle) do nothing;

insert into membres (id, prenom, emoji, couleur, parent, priorite, ordre, naime_pas) values
  ('marc',      'Marc',      '🧔',    'bleu', true,  1, 1, '{}'),
  ('nadine',    'Nadine',    '👩',    'rose', true,  2, 2, '{"ragoût","porc"}'),
  ('aleck',     'Aleck',     '🧑',    'bleu', false, 0, 3, '{"tout ce qui vient de la mer"}'),
  ('william',   'William',   '👱',    'bleu', false, 0, 4, '{"jambon"}'),
  ('raphaelle', 'Raphaelle', '👩‍🦰', 'rose', false, 0, 5, '{}')
on conflict (id) do nothing;

-- Nettoyage (re-executable) : les photos et les adresses ne sont plus permises
-- comme emoji. Tout membre concerne retrouve un emoji neutre.
update membres set emoji = '🙂'
 where emoji is null
    or trim(emoji) = ''
    or emoji ~* '^(data:|http)'
    or length(emoji) > 16;

-- ---------------------------------------------------------------------
--  Fonctions internes
-- ---------------------------------------------------------------------
create or replace function _reglage(p text) returns text
language sql stable security definer set search_path = public as $$
  select valeur from reglages where cle = p
$$;

create or replace function _maintenant() returns timestamp
language sql stable security definer set search_path = public as $$
  select now() at time zone _reglage('fuseau')
$$;

create or replace function _aujourdhui() returns date
language sql stable security definer set search_path = public as $$
  select _maintenant()::date
$$;

create or replace function _jour_fr(d date) returns text
language sql immutable as $$
  select (array['dimanche','lundi','mardi','mercredi','jeudi','vendredi','samedi'])[extract(dow from d)::int + 1]
      || ' ' || extract(day from d)::int || ' '
      || (array['janvier','février','mars','avril','mai','juin','juillet','août','septembre','octobre','novembre','décembre'])[extract(month from d)::int]
$$;

create or replace function _heure_fr(t timestamptz) returns text
language sql stable security definer set search_path = public as $$
  select extract(hour from t at time zone _reglage('fuseau'))::int || 'h'
      || lpad(extract(minute from t at time zone _reglage('fuseau'))::int::text, 2, '0')
$$;

create or replace function _qui(p_jeton uuid) returns membres
language plpgsql stable security definer set search_path = public as $$
declare m membres;
begin
  select mb.* into m from sessions s join membres mb on mb.id = s.membre where s.jeton = p_jeton;
  if not found then raise exception 'SESSION_INVALIDE'; end if;
  return m;
end $$;

-- Un emoji seulement : ni photo (data:...), ni adresse Internet (http...), 16 caracteres au plus.
-- Renvoie l'emoji nettoye, ou null si rien n'a ete fourni (l'appelant garde alors l'emoji actuel).
create or replace function _verifier_emoji(p_emoji text) returns text
language plpgsql immutable as $$
declare v text := nullif(trim(coalesce(p_emoji, '')), '');
begin
  if v is null then return null; end if;
  if v ~* '^(data:|http)' then
    raise exception 'Un emoji ne peut pas être une photo ni une adresse Internet. Choisis un emoji.';
  end if;
  if length(v) > 16 then
    raise exception 'Cet emoji est trop long : 16 caractères au maximum.';
  end if;
  return v;
end $$;

-- Clé anti-doublon d'un nom de repas : minuscules, sans accents ni ponctuation, sans les
-- petits mots (au, aux, de, la…), mots de plus de 4 lettres au singulier (s ou x final retiré).
-- « Tacos aux crevettes » et « tacos crevette » donnent la même clé : « taco crevette ».
create or replace function _cle_plat(p text) returns text
language sql immutable as $$
  select coalesce(string_agg(case when length(w) > 4 and w ~ '[sx]$' then left(w, -1) else w end, ' ' order by n), '')
  from regexp_split_to_table(
         regexp_replace(
           lower(translate(replace(replace(replace(replace(coalesce(p, ''), 'œ', 'oe'), 'Œ', 'oe'), 'æ', 'ae'), 'Æ', 'ae'),
                 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿÀÂÄÁÃÅÇÉÈÊËÍÌÎÏÑÓÒÔÖÕÚÙÛÜÝ',
                 'aaaaaaceeeeiiiinooooouuuuyyaaaaaaceeeeiiiinooooouuuuy')),
           '[^a-z0-9]+', ' ', 'g'),
         ' ') with ordinality as t(w, n)
  where w <> '' and w not in ('a', 'au', 'aux', 'de', 'du', 'des', 'd', 'la', 'le', 'les', 'l', 'et', 'en', 'un', 'une')
$$;

-- Le repas de la banque qui correspond à ce nom ; il est créé s'il n'existe pas encore.
-- S'il existe sans ingrédients, il reçoit ceux fournis. Renvoie null si le nom est vide.
create or replace function _plat_pour(p_membre text, p_nom text, p_ingredients text) returns uuid
language plpgsql security definer set search_path = public as $$
declare k text := _cle_plat(p_nom); pid uuid; ingr text := coalesce(trim(p_ingredients), '');
begin
  if k = '' then return null; end if;
  insert into plats (nom, cle, ingredients, cree_par, modifie_par)
    values (left(trim(p_nom), 80), k, left(ingr, 200), p_membre, p_membre)
    on conflict (cle) do nothing returning id into pid;
  if pid is null then
    select id into pid from plats where cle = k;
    if ingr <> '' then update plats set ingredients = left(ingr, 200) where id = pid and ingredients = ''; end if;
  end if;
  return pid;
end $$;

create or replace function _notifier(p_sujet text, p_titre text, p_message text, p_tag text default 'fork_and_knife', p_priorite int default 3)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if coalesce(p_sujet, '') = '' then return; end if;
  perform net.http_post(
    url     := _reglage('serveur_ntfy'),
    body    := jsonb_build_object('topic', p_sujet, 'title', p_titre, 'message', p_message,
                                  'tags', jsonb_build_array(p_tag), 'priority', p_priorite)
               || case when coalesce(_reglage('url_app'), '') <> ''
                       then jsonb_build_object('click', _reglage('url_app')) else '{}'::jsonb end,
    headers := '{"Content-Type": "application/json"}'::jsonb
  );
end $$;

create or replace function _choisir(m membres, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare s suggestions; cur suggestions; cp membres;
begin
  if not m.parent then raise exception 'Seuls Nadine et Marc peuvent choisir le repas officiel.'; end if;
  select * into s from suggestions where id = p_id;
  if not found then raise exception 'Suggestion introuvable.'; end if;
  select * into cur from suggestions where jour = s.jour and choisi limit 1;
  if found then
    if cur.id = s.id then return; end if;
    select * into cp from membres where id = cur.choisi_par;
    if cp.priorite > m.priorite then
      raise exception '% a déjà choisi le repas de ce jour; son choix a priorité.', cp.prenom;
    end if;
    update suggestions set choisi = false, choisi_par = null, choisi_le = null where id = cur.id;
  end if;
  update suggestions set choisi = true, choisi_par = m.id, choisi_le = now() where id = s.id;
  insert into journal (par, membre, jour, texte)
    values (m.id, m.id, s.jour, 'Repas choisi pour le souper du ' || _jour_fr(s.jour) || ' : ' || s.titre);
end $$;

-- ---------------------------------------------------------------------
--  Fonctions appelées par l'application
-- ---------------------------------------------------------------------
create or replace function list_membres() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'prenom', prenom, 'emoji', emoji, 'couleur', couleur,
                                               'parent', parent, 'a_nip', pin_hash is not null) order by ordre), '[]')
  from membres
$$;

create or replace function connexion(p_membre text, p_nip text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare m membres; j uuid;
begin
  if p_nip is null or p_nip !~ '^[0-9]{4}$' then return jsonb_build_object('erreur', 'Le NIP doit contenir 4 chiffres.'); end if;
  select * into m from membres where id = p_membre for update;
  if not found then return jsonb_build_object('erreur', 'Membre inconnu.'); end if;
  if m.bloque_jusqua is not null and m.bloque_jusqua > now() then
    return jsonb_build_object('erreur', 'Trop d''essais. Réessaie dans 15 minutes.');
  end if;
  if m.bloque_jusqua is not null then
    update membres set echecs = 0, bloque_jusqua = null where id = m.id;
    m.echecs := 0;
  end if;
  if m.pin_hash is null then
    update membres set pin_hash = crypt(p_nip, gen_salt('bf')), echecs = 0 where id = m.id;
  elsif crypt(p_nip, m.pin_hash) <> m.pin_hash then
    update membres set echecs = m.echecs + 1,
                       bloque_jusqua = case when m.echecs + 1 >= 5 then now() + interval '15 minutes' end
     where id = m.id;
    return jsonb_build_object('erreur', 'NIP incorrect.');
  else
    update membres set echecs = 0 where id = m.id;
  end if;
  insert into sessions (membre) values (m.id) returning jeton into j;
  return jsonb_build_object('jeton', j);
end $$;

create or replace function deconnexion(p_jeton uuid) returns void
language sql security definer set search_path = public as $$
  delete from sessions where jeton = p_jeton
$$;

create or replace function donnees(p_jeton uuid, p_debut date, p_fin date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  return jsonb_build_object(
    'moi', m.id,
    'heure_limite', _reglage('heure_limite')::int,
    'heure_rappel', _reglage('heure_rappel')::int,
    'sujet_parents', case when m.parent then _reglage('sujet_parents') end,
    'membres', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', id, 'prenom', prenom, 'emoji', emoji, 'couleur', couleur, 'parent', parent,
                  'priorite', priorite, 'aime', aime, 'naime_pas', naime_pas, 'allergies', allergies,
                  'sujet_ntfy', case when id = m.id then sujet_ntfy end) order by ordre), '[]') from membres),
    'presences',   (select coalesce(jsonb_agg(to_jsonb(p)), '[]') from presences p where jour between p_debut and p_fin),
    'invites',     (select coalesce(jsonb_agg(to_jsonb(i)), '[]') from invites i where jour between p_debut and p_fin),
    'suggestions', (select coalesce(jsonb_agg(to_jsonb(s)), '[]') from suggestions s where jour between p_debut and p_fin),
    'votes',       (select coalesce(jsonb_agg(to_jsonb(v)), '[]') from votes v where jour between p_debut and p_fin),
    'plats',       (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nom', p.nom, 'cle', p.cle, 'ingredients', p.ingredients,
                      'articles', (select coalesce(jsonb_agg(a.texte order by a.ordre), '[]') from plat_articles a where a.plat = p.id))
                      order by lower(p.nom)), '[]') from plats p),
    'horaires_souper', (select coalesce(jsonb_agg(jsonb_build_object('jour', jour, 'heure', to_char(heure, 'HH24:MI'))), '[]') from horaires_souper where jour between p_debut and p_fin),
    'presence_maison', (select coalesce(jsonb_agg(jsonb_build_object('jour', jour, 'membre', membre,
                          'arrivee', case when arrivee is null then null else to_char(arrivee, 'HH24:MI') end,
                          'depart', case when depart is null then null else to_char(depart, 'HH24:MI') end)), '[]')
                        from presence_maison where jour between p_debut and p_fin),
    'epicerie',    _epicerie(),
    'journal',    (select coalesce(jsonb_agg(to_jsonb(x) order by x.quand desc), '[]')
                      from (select * from journal order by quand desc limit 40) x)
  );
end $$;

create or replace function enregistrer_presence_maison(
  p_jeton uuid, p_membre text, p_jour date, p_arrivee text, p_depart text
) returns void language plpgsql security definer set search_path = public as $$
declare
  m membres := _qui(p_jeton);
  cible membres;
  actuel presence_maison;
  arrivee_txt text := nullif(trim(p_arrivee), '');
  depart_txt text := nullif(trim(p_depart), '');
begin
  if m.id <> p_membre and m.id not in ('nadine','marc') then
    raise exception 'Tu ne peux modifier que ta propre période.';
  end if;
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  select * into cible from membres where id = p_membre;
  if not found then raise exception 'Membre inconnu.'; end if;
  if (arrivee_txt is not null and arrivee_txt !~ '^(0[0-9]|1[0-9]|2[0-3]):[0-5][0-9]$')
     or (depart_txt is not null and depart_txt !~ '^(0[0-9]|1[0-9]|2[0-3]):[0-5][0-9]$') then
    raise exception 'Indique des heures valides au format 24 h.';
  end if;
  if arrivee_txt is not null and depart_txt is not null and arrivee_txt > depart_txt then
    raise exception 'L’heure d’arrivée doit précéder l’heure de départ.';
  end if;
  select * into actuel from presence_maison where jour = p_jour and membre = p_membre;
  if arrivee_txt is null and depart_txt is null then
    if not found then return; end if;
    delete from presence_maison where jour = p_jour and membre = p_membre;
    insert into journal (par, membre, jour, texte)
      values (m.id, p_membre, p_jour, 'Période à la maison retirée pour ' || cible.prenom);
    return;
  end if;
  if found and actuel.arrivee is not distinct from arrivee_txt::time
            and actuel.depart is not distinct from depart_txt::time then return; end if;
  insert into presence_maison (jour, membre, arrivee, depart, modifie_par, modifie_le)
    values (p_jour, p_membre, arrivee_txt::time, depart_txt::time, m.id, now())
    on conflict (jour, membre) do update set arrivee = excluded.arrivee, depart = excluded.depart,
      modifie_par = m.id, modifie_le = now();
  insert into journal (par, membre, jour, texte)
    values (m.id, p_membre, p_jour, 'Période à la maison de ' || cible.prenom || ' : '
      || concat_ws(' · ', case when arrivee_txt is not null then 'arrivée ' || arrivee_txt end,
                            case when depart_txt is not null then 'départ ' || depart_txt end));
end $$;

create or replace function enregistrer_heure_souper(p_jeton uuid, p_jour date, p_heure text) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  if not m.parent then raise exception 'Seuls les parents peuvent fixer l''heure du souper.'; end if;
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  if coalesce(trim(p_heure), '') = '' then
    delete from horaires_souper where jour = p_jour;
    insert into journal (par, membre, jour, texte) values (m.id, m.id, p_jour, 'Heure du souper retirée');
    return;
  end if;
  if p_heure !~ '^(0[0-9]|1[0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Indique une heure valide.'; end if;
  insert into horaires_souper (jour, heure, modifie_par, modifie_le)
    values (p_jour, p_heure::time, m.id, now())
    on conflict (jour) do update set heure = excluded.heure, modifie_par = m.id, modifie_le = now();
  insert into journal (par, membre, jour, texte) values (m.id, m.id, p_jour, 'Heure du souper fixée à ' || p_heure);
end $$;

create or replace function enregistrer_presence(p_jeton uuid, p_membre text, p_jour date, p_champ text, p_valeur text)
returns void language plpgsql security definer set search_path = public as $$
declare
  m membres := _qui(p_jeton);
  cible membres;
  ancien text;
  libelle text;
begin
  if m.id <> p_membre and not m.parent then raise exception 'Tu ne peux modifier que ta propre présence.'; end if;
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  select * into cible from membres where id = p_membre;
  if not found then raise exception 'Membre inconnu.'; end if;

  if p_champ = 'souper' then
    if p_valeur not in ('present','absent') then raise exception 'Valeur invalide.'; end if;
    select souper into ancien from presences where jour = p_jour and membre = p_membre;
    if ancien is not distinct from p_valeur then return; end if;
    insert into presences (jour, membre, souper, souper_maj, souper_par) values (p_jour, p_membre, p_valeur, now(), m.id)
      on conflict (jour, membre) do update set souper = excluded.souper, souper_maj = now(), souper_par = m.id;
    libelle := 'Souper du ' || _jour_fr(p_jour) || ' : ' || case p_valeur when 'present' then 'présent(e)' else 'absent(e)' end;
  elsif p_champ = 'lunch' then
    if p_valeur not in ('aucun','froid','chaud') then raise exception 'Valeur invalide.'; end if;
    select lunch into ancien from presences where jour = p_jour and membre = p_membre;
    if ancien is not distinct from p_valeur then return; end if;
    insert into presences (jour, membre, lunch, lunch_maj, lunch_par) values (p_jour, p_membre, p_valeur, now(), m.id)
      on conflict (jour, membre) do update set lunch = excluded.lunch, lunch_maj = now(), lunch_par = m.id;
    libelle := 'Lunch du ' || _jour_fr(p_jour) || ' : '
            || case p_valeur when 'aucun' then 'aucun' when 'froid' then 'froid (école)' else 'chaud (maison)' end;
  else
    raise exception 'Champ invalide.';
  end if;

  insert into journal (par, membre, jour, texte) values (m.id, p_membre, p_jour, libelle);

  -- Annulation d'une présence déjà confirmée : avis aux parents
  if (p_champ = 'souper' and ancien = 'present' and p_valeur = 'absent')
     or (p_champ = 'lunch' and ancien in ('froid','chaud') and p_valeur = 'aucun') then
    perform _notifier(
      _reglage('sujet_parents'),
      '❌ ' || cible.prenom || ' annule',
      libelle || ' — changement fait à ' || _heure_fr(now())
        || case when m.id <> cible.id then ' par ' || m.prenom else '' end || '.',
      'x', 4);
  end if;
end $$;

create or replace function enregistrer_invite(p_jeton uuid, p_id uuid, p_jour date, p_nom text, p_allergies text[], p_naime_pas text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); g invites; nid uuid;
begin
  if coalesce(trim(p_nom), '') = '' then raise exception 'Indique le nom de la personne invitée.'; end if;
  if p_id is null then
    if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
    insert into invites (jour, nom, allergies, naime_pas, invite_par)
      values (p_jour, trim(p_nom), coalesce(p_allergies, '{}'), coalesce(p_naime_pas, '{}'), m.id) returning id into nid;
    insert into journal (par, membre, jour, texte)
      values (m.id, m.id, p_jour, 'Invité(e) au souper du ' || _jour_fr(p_jour) || ' : ' || trim(p_nom));
    return nid;
  end if;
  select * into g from invites where id = p_id;
  if not found then raise exception 'Invité introuvable.'; end if;
  if g.invite_par <> m.id and not m.parent then raise exception 'Seule la personne qui a invité ou un parent peut modifier cet invité.'; end if;
  update invites set nom = trim(p_nom), allergies = coalesce(p_allergies, '{}'), naime_pas = coalesce(p_naime_pas, '{}') where id = p_id;
  return p_id;
end $$;

create or replace function supprimer_invite(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); g invites;
begin
  select * into g from invites where id = p_id;
  if not found then return; end if;
  if g.invite_par <> m.id and not m.parent then raise exception 'Seule la personne qui a invité ou un parent peut retirer cet invité.'; end if;
  delete from invites where id = p_id;
  insert into journal (par, membre, jour, texte)
    values (m.id, g.invite_par, g.jour, 'Invité(e) retiré(e) du souper du ' || _jour_fr(g.jour) || ' : ' || g.nom);
end $$;

-- Suggestion d'un repas. Depuis le 2026-11-29, la suggestion N'AJOUTE PLUS rien à la banque :
-- elle est seulement reliée au repas de la banque qui porte le même nom (même clé), s'il existe.
-- Pour ajouter aussi le repas à la banque : proposer_repas_et_plat (ci-dessous).
create or replace function proposer_repas(p_jeton uuid, p_jour date, p_titre text, p_ingredients text, p_choisir boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); nid uuid;
begin
  if coalesce(trim(p_titre), '') = '' then raise exception 'Indique le nom du repas.'; end if;
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  insert into suggestions (jour, titre, ingredients, propose_par, plat)
    values (p_jour, trim(p_titre), coalesce(trim(p_ingredients), ''), m.id,
            (select id from plats where cle = _cle_plat(p_titre))) returning id into nid;
  insert into journal (par, membre, jour, texte)
    values (m.id, m.id, p_jour, 'Suggestion pour le souper du ' || _jour_fr(p_jour) || ' : ' || trim(p_titre));
  if p_choisir then perform _choisir(m, nid); end if;
  return nid;
end $$;

-- Suggestion d'un repas qui n'est pas dans la banque ET ajout de ce repas à la banque, d'un seul coup
-- (si une vérification échoue, rien n'est enregistré). Tout membre peut le faire.
-- Obligatoires : le nom, les ingrédients principaux et au moins un article d'épicerie.
create or replace function proposer_repas_et_plat(p_jeton uuid, p_jour date, p_titre text, p_ingredients text,
                                                  p_articles text[], p_choisir boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); pid uuid; nid uuid;
begin
  if coalesce(trim(p_titre), '') = '' then raise exception 'Indique le nom du repas.'; end if;
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  if coalesce(trim(p_ingredients), '') = '' then
    raise exception 'Indique les ingrédients principaux pour ajouter ce repas à la banque.';
  end if;
  if not exists (select 1 from unnest(coalesce(p_articles, '{}')) a where trim(coalesce(a, '')) <> '') then
    raise exception 'Indique au moins un article d''épicerie pour ajouter ce repas à la banque.';
  end if;
  -- Mêmes vérifications que la fenêtre de la banque (nom trop long, déjà dans la banque, 60 articles au plus).
  pid := enregistrer_plat(p_jeton, null, p_titre, p_ingredients, p_articles);
  insert into suggestions (jour, titre, ingredients, propose_par, plat)
    values (p_jour, trim(p_titre), trim(p_ingredients), m.id, pid) returning id into nid;
  insert into journal (par, membre, jour, texte)
    values (m.id, m.id, p_jour, 'Suggestion pour le souper du ' || _jour_fr(p_jour) || ' : ' || trim(p_titre));
  if p_choisir then perform _choisir(m, nid); end if;
  return nid;
end $$;

create or replace function choisir_repas(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _choisir(_qui(p_jeton), p_id);
end $$;

create or replace function retirer_choix(p_jeton uuid, p_jour date) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); cur suggestions; cp membres;
begin
  if not m.parent then raise exception 'Seuls Nadine et Marc peuvent changer le repas officiel.'; end if;
  select * into cur from suggestions where jour = p_jour and choisi limit 1;
  if not found then return; end if;
  select * into cp from membres where id = cur.choisi_par;
  if cp.priorite > m.priorite then raise exception 'Le choix de % a priorité.', cp.prenom; end if;
  update suggestions set choisi = false, choisi_par = null, choisi_le = null where id = cur.id;
  insert into journal (par, membre, jour, texte)
    values (m.id, m.id, p_jour, 'Choix de repas retiré pour le ' || _jour_fr(p_jour) || ' : ' || cur.titre);
end $$;

create or replace function supprimer_suggestion(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); s suggestions; cp membres;
begin
  select * into s from suggestions where id = p_id;
  if not found then return; end if;
  if s.propose_par <> m.id and not m.parent then raise exception 'Seule la personne qui a suggéré ou un parent peut supprimer.'; end if;
  if s.choisi then
    if not m.parent then raise exception 'Ce repas est déjà choisi; seul un parent peut le retirer.'; end if;
    select * into cp from membres where id = s.choisi_par;
    if cp.priorite > m.priorite then raise exception 'Le choix de % a priorité.', cp.prenom; end if;
  end if;
  delete from suggestions where id = p_id;
  insert into journal (par, membre, jour, texte)
    values (m.id, s.propose_par, s.jour, 'Suggestion supprimée pour le ' || _jour_fr(s.jour) || ' : ' || s.titre);
end $$;

-- Vote : tout membre, un seul vote par jour (voter ailleurs déplace le vote).
-- Le vote se ferme dès qu'un parent a choisi le repas officiel de ce jour.
create or replace function voter_repas(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); s suggestions;
begin
  select * into s from suggestions where id = p_id;
  if not found then raise exception 'Suggestion introuvable.'; end if;
  if s.jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  if exists (select 1 from suggestions where jour = s.jour and choisi) then
    raise exception 'Le repas officiel de ce jour est déjà choisi : le vote est fermé.';
  end if;
  insert into votes (jour, membre, suggestion) values (s.jour, m.id, s.id)
    on conflict (jour, membre) do update set suggestion = excluded.suggestion, quand = now();
end $$;

create or replace function retirer_vote(p_jeton uuid, p_jour date) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  if p_jour < _aujourdhui() then raise exception 'Cette journée est passée.'; end if;
  if exists (select 1 from suggestions where jour = p_jour and choisi) then
    raise exception 'Le repas officiel de ce jour est déjà choisi : le vote est fermé.';
  end if;
  delete from votes where jour = p_jour and membre = m.id;
end $$;

-- Banque de repas : ajouter (p_id null) ou modifier un repas. Tout membre peut le faire.
-- p_articles null = on ne touche pas aux articles ; sinon la liste remplace l'ancienne.
create or replace function enregistrer_plat(p_jeton uuid, p_id uuid, p_nom text, p_ingredients text, p_articles text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); k text := _cle_plat(p_nom); autre plats; pid uuid := p_id;
begin
  if coalesce(trim(p_nom), '') = '' or k = '' then raise exception 'Indique le nom du repas.'; end if;
  if length(trim(p_nom)) > 80 then raise exception 'Le nom du repas est trop long (80 caractères au maximum).'; end if;
  select * into autre from plats where cle = k and id is distinct from p_id;
  if found then raise exception '% est déjà dans la banque.', autre.nom; end if;
  if pid is null then
    insert into plats (nom, cle, ingredients, cree_par, modifie_par)
      values (trim(p_nom), k, left(coalesce(trim(p_ingredients), ''), 200), m.id, m.id) returning id into pid;
  else
    update plats set nom = trim(p_nom), cle = k, ingredients = left(coalesce(trim(p_ingredients), ''), 200),
                     modifie_par = m.id, modifie_le = now()
     where id = pid;
    if not found then raise exception 'Ce repas n''est plus dans la banque.'; end if;
  end if;
  if p_articles is not null then
    if cardinality(p_articles) > 60 then raise exception 'Trop d''articles (60 au maximum).'; end if;
    delete from plat_articles where plat = pid;
    insert into plat_articles (plat, texte, ordre)
      select pid, left(trim(a), 120), row_number() over (order by n)
        from unnest(p_articles) with ordinality as t(a, n)
       where trim(coalesce(a, '')) <> '';
  end if;
  return pid;
end $$;

-- Banque de repas : ajouter plusieurs noms d'un coup (un par ligne dans l'app).
-- Renvoie le nombre d'ajouts et les noms déjà présents (doublons repérés par la clé).
create or replace function ajouter_plats(p_jeton uuid, p_noms text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); nom text; k text; ajoutes int := 0; existants text[] := '{}'; vus text[] := '{}'; pid uuid;
begin
  if cardinality(coalesce(p_noms, '{}')) > 200 then raise exception 'Trop de repas d''un coup (200 au maximum).'; end if;
  foreach nom in array coalesce(p_noms, '{}') loop
    nom := left(trim(coalesce(nom, '')), 80);
    k := _cle_plat(nom);
    continue when k = '' or k = any(vus);   -- ligne vide, ou déjà vue plus haut dans la même liste
    vus := array_append(vus, k);
    insert into plats (nom, cle, cree_par, modifie_par) values (nom, k, m.id, m.id)
      on conflict (cle) do nothing returning id into pid;
    if pid is null then existants := array_append(existants, (select p.nom from plats p where p.cle = k));
    else ajoutes := ajoutes + 1; end if;
  end loop;
  return jsonb_build_object('ajoutes', ajoutes, 'existants', to_jsonb(existants));
end $$;

-- Banque de repas : retirer un repas (parents seulement). Les suggestions gardent leur nom.
create or replace function supprimer_plat(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  if not m.parent then raise exception 'Seuls les parents peuvent retirer un repas de la banque.'; end if;
  delete from plats where id = p_id;
end $$;

-- ---------------------------------------------------------------------
--  Épicerie partagée. Toute la famille peut tout faire.
-- ---------------------------------------------------------------------
-- Ce que l'app reçoit : les jours choisis (à partir d'aujourd'hui), les articles des repas
-- cochés AUJOURD'HUI (ceux d'hier sont donc décochés d'office) et les articles ajoutés à la main.
create or replace function _epicerie() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'jours',  (select coalesce(jsonb_agg(jour order by jour), '[]') from epicerie_jours where jour >= _aujourdhui()),
    'coches', (select coalesce(jsonb_agg(jsonb_build_object('cle', cle, 'par', par) order by cle), '[]')
                 from epicerie_coches where jour = _aujourdhui()),
    'ajouts', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'texte', texte, 'ajoute_par', ajoute_par,
                 'coche', coche, 'coche_par', coche_par) order by ajoute_le, id), '[]') from epicerie_ajouts),
    'ordre',  (select coalesce(jsonb_agg(cle order by rang, cle), '[]') from epicerie_ordre)
  )
$$;

-- Ménage fait à chaque écriture : jours passés, coches d'un jour passé, et place des ajouts effacés.
create or replace function _epicerie_menage() returns void
language sql security definer set search_path = public as $$
  delete from epicerie_jours  where jour < _aujourdhui();
  delete from epicerie_coches where jour < _aujourdhui();
  delete from epicerie_ordre  where cle like 'ajout:%'
     and substr(cle, 7) not in (select id::text from epicerie_ajouts);
$$;

-- Lecture légère, appelée toutes les 5 secondes quand la page Épicerie est ouverte.
create or replace function epicerie(p_jeton uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _qui(p_jeton);
  return _epicerie();
end $$;

-- Jours choisis. p_mode : 'ajouter' ou 'retirer' ces jours, ou 'remplacer' tout le choix par eux.
create or replace function epicerie_choisir_jours(p_jeton uuid, p_jours date[], p_mode text) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  perform _epicerie_menage();
  if p_mode not in ('ajouter', 'retirer', 'remplacer') then raise exception 'Mode inconnu.'; end if;
  if cardinality(coalesce(p_jours, '{}')) > 31 then raise exception 'Trop de jours (31 au maximum).'; end if;
  if p_mode = 'retirer' then
    delete from epicerie_jours where jour = any(coalesce(p_jours, '{}'));
    return;
  end if;
  if p_mode = 'remplacer' then delete from epicerie_jours where true; end if;
  insert into epicerie_jours (jour, par)
    select distinct d, m.id from unnest(coalesce(p_jours, '{}')) as d
     where d between _aujourdhui() and _aujourdhui() + 30
    on conflict (jour) do nothing;
end $$;

-- Cocher (p_coche = true) ou décocher un article d'un repas.
create or replace function epicerie_cocher(p_jeton uuid, p_cle text, p_coche boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); k text := left(lower(trim(coalesce(p_cle, ''))), 120);
begin
  perform _epicerie_menage();
  if k = '' then raise exception 'Article vide.'; end if;
  if p_coche then
    insert into epicerie_coches (cle, jour, par) values (k, _aujourdhui(), m.id)
      on conflict (cle) do update set jour = excluded.jour, par = excluded.par, quand = now();
  else
    delete from epicerie_coches where cle = k;
  end if;
end $$;

-- Ajouter un article à la main. Renvoie son identifiant.
create or replace function epicerie_ajouter(p_jeton uuid, p_texte text) returns uuid
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); t text := trim(coalesce(p_texte, '')); nid uuid;
begin
  perform _epicerie_menage();
  if t = '' then raise exception 'Écris l''article à ajouter.'; end if;
  if length(t) > 120 then raise exception 'L''article est trop long (120 caractères au maximum).'; end if;
  if (select count(*) from epicerie_ajouts) >= 200 then
    raise exception 'La liste est pleine (200 articles ajoutés). Appuie sur « Épicerie terminée » ou efface des articles.';
  end if;
  insert into epicerie_ajouts (texte, ajoute_par) values (t, m.id) returning id into nid;
  return nid;
end $$;

-- Cocher ou décocher un article ajouté à la main.
create or replace function epicerie_cocher_ajout(p_jeton uuid, p_id uuid, p_coche boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  perform _epicerie_menage();
  update epicerie_ajouts
     set coche = coalesce(p_coche, false),
         coche_par = case when p_coche then m.id end,
         coche_le  = case when p_coche then now() end
   where id = p_id;
  if not found then raise exception 'Cet article n''est plus dans la liste.'; end if;
end $$;

-- Effacer un article ajouté à la main (par exemple, ajouté par erreur).
create or replace function epicerie_supprimer_ajout(p_jeton uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  delete from epicerie_ajouts where id = p_id;
  perform _epicerie_menage();   -- après la suppression : efface aussi la place de cet article
end $$;

-- « Épicerie terminée » : les articles des repas sont décochés, les ajouts cochés (achetés) sont
-- effacés, les ajouts pas cochés restent, et les jours choisis sont désélectionnés.
create or replace function epicerie_terminee(p_jeton uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  delete from epicerie_coches where true;   -- « where true » : Supabase refuse un delete sans where venant de l'app
  delete from epicerie_ajouts where coche;
  delete from epicerie_jours where true;
  perform _epicerie_menage();               -- efface aussi la place des ajouts effacés (l'ordre des autres est gardé)
end $$;

-- Ordre de la liste (flèches ▲ ▼) : l'app envoie TOUTE la liste des clés, de haut en bas.
-- Elle remplace l'ordre précédent (le dernier qui déplace un article a raison).
create or replace function epicerie_ordonner(p_jeton uuid, p_cles text[]) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton);
begin
  if cardinality(coalesce(p_cles, '{}')) > 2000 then raise exception 'Liste trop longue (2000 articles au maximum).'; end if;
  delete from epicerie_ordre where true;
  insert into epicerie_ordre (cle, rang)
    select k, min(n)::int - 1
      from unnest(coalesce(p_cles, '{}')) with ordinality as t(c, n),
           lateral (select left(lower(trim(coalesce(c, ''))), 130) as k) x
     where k <> ''
     group by k;
  perform _epicerie_menage();
end $$;

create or replace function ajouter_membre(p_jeton uuid, p_prenom text, p_emoji text, p_couleur text, p_parent boolean)
returns text language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); nom text; v_id text;
begin
  if not m.parent then raise exception 'Seuls les parents peuvent ajouter un membre.'; end if;
  nom := trim(coalesce(p_prenom, ''));
  if nom = '' then raise exception 'Le prénom est obligatoire.'; end if;
  if p_couleur is null or p_couleur not in ('rose','bleu') then raise exception 'Couleur invalide.'; end if;
  -- identifiant : prénom en minuscules, sans accents (ex. « Océane » → « oceane »)
  v_id := translate(lower(nom), 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ', 'aaaaaaceeeeiiiinooooouuuuyyoa');
  v_id := regexp_replace(v_id, '[^a-z0-9]+', '-', 'g');
  v_id := regexp_replace(v_id, '^-+|-+$', '', 'g');
  if v_id = '' then v_id := 'membre'; end if;
  while exists (select 1 from membres mb where mb.id = v_id) loop
    v_id := regexp_replace(v_id, '-[0-9]+$', '') || '-' || floor(random() * 1000)::int::text;
  end loop;
  insert into membres (id, prenom, emoji, couleur, parent, priorite, ordre, aime, naime_pas, allergies, sujet_ntfy)
  values (v_id, nom, coalesce(_verifier_emoji(p_emoji), '🙂'), p_couleur, coalesce(p_parent, false), 0,
          (select coalesce(max(ordre), 0) + 1 from membres), '', '{}', '{}', 'repas-' || replace(gen_random_uuid()::text, '-', ''));
  insert into journal (par, membre, texte) values (m.id, v_id, 'Membre ajouté : ' || nom);
  return v_id;
end $$;

create or replace function supprimer_membre(p_jeton uuid, p_membre text) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); c membres;
begin
  if m.id not in ('nadine','marc') then raise exception 'Seule Nadine ou Marc peut supprimer un membre.'; end if;
  if p_membre = m.id then raise exception 'Tu ne peux pas te supprimer toi-même.'; end if;
  select * into c from membres where id = p_membre;
  if not found then raise exception 'Membre inconnu.'; end if;
  delete from sessions where membre = p_membre;
  delete from presences where membre = p_membre;
  update invites set invite_par = m.id where invite_par = p_membre;
  update suggestions set propose_par = m.id where propose_par = p_membre;
  update suggestions set choisi_par = null where choisi_par = p_membre;
  delete from journal where membre = p_membre or par = p_membre;
  delete from membres where id = p_membre;
  insert into journal (par, membre, texte) values (m.id, p_membre, 'Membre supprimé : ' || c.prenom);
end $$;

create or replace function enregistrer_profil(p_jeton uuid, p_membre text, p_emoji text, p_aime text, p_naime_pas text[], p_allergies text[])
returns void language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); c membres;
begin
  if m.id <> p_membre and not m.parent then raise exception 'Tu ne peux modifier que ton propre profil.'; end if;
  update membres set emoji = coalesce(_verifier_emoji(p_emoji), emoji), aime = coalesce(p_aime, ''),
                     naime_pas = coalesce(p_naime_pas, '{}'), allergies = coalesce(p_allergies, '{}')
   where id = p_membre returning * into c;
  if not found then raise exception 'Membre inconnu.'; end if;
  insert into journal (par, membre, texte) values (m.id, p_membre, 'Profil de ' || c.prenom || ' mis à jour');
end $$;

create or replace function changer_nip(p_jeton uuid, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare m membres := _qui(p_jeton);
begin
  if p_nouveau is null or p_nouveau !~ '^[0-9]{4}$' then raise exception 'Le NIP doit contenir 4 chiffres.'; end if;
  update membres set pin_hash = crypt(p_nouveau, gen_salt('bf')) where id = m.id;
end $$;

create or replace function reinitialiser_nip(p_jeton uuid, p_membre text) returns void
language plpgsql security definer set search_path = public as $$
declare m membres := _qui(p_jeton); c membres;
begin
  if not m.parent then raise exception 'Seuls les parents peuvent réinitialiser un NIP.'; end if;
  update membres set pin_hash = null, echecs = 0, bloque_jusqua = null where id = p_membre returning * into c;
  if not found then raise exception 'Membre inconnu.'; end if;
  delete from sessions where membre = p_membre;
  insert into journal (par, membre, texte) values (m.id, p_membre, 'NIP de ' || c.prenom || ' réinitialisé');
end $$;

-- ---------------------------------------------------------------------
--  Banque de repas : import UNIQUE des suggestions déjà faites (dans l'ordre où elles
--  ont été faites). Le réglage « banque_importee » empêche de recommencer : un repas
--  retiré de la banque par un parent ne revient donc pas à la prochaine exécution.
-- ---------------------------------------------------------------------
do $$
declare s suggestions;
begin
  if not exists (select 1 from reglages where cle = 'banque_importee') then
    for s in select * from suggestions where plat is null order by cree loop
      update suggestions set plat = _plat_pour(s.propose_par, s.titre, s.ingredients) where id = s.id;
    end loop;
    insert into reglages (cle, valeur) values ('banque_importee', now()::text);
  end if;
end $$;

-- ---------------------------------------------------------------------
--  Rappel automatique (seulement aux personnes qui n'ont pas répondu)
-- ---------------------------------------------------------------------
create or replace function envoyer_rappels() returns void
language plpgsql security definer set search_path = public as $$
declare
  auj date := _aujourdhui();
  m membres;
  manque text[];
begin
  if extract(hour from _maintenant())::int <> _reglage('heure_rappel')::int then return; end if;
  for m in select * from membres order by ordre loop
    manque := '{}';
    if not exists (select 1 from presences where jour = auj and membre = m.id and souper is not null) then
      manque := array_append(manque, 'ton souper de ce soir');
    end if;
    if not exists (select 1 from presences where jour = auj + 1 and membre = m.id and lunch is not null) then
      manque := array_append(manque, 'ton lunch de demain');
    end if;
    if cardinality(manque) > 0 then
      perform _notifier(m.sujet_ntfy,
        '⏰ Repas : réponds avant ' || _reglage('heure_limite') || 'h',
        m.prenom || ', indique ' || array_to_string(manque, ' et ') || '. Sans réponse, tu seras considéré(e) absent(e).',
        'alarm_clock', 4);
    end if;
  end loop;
end $$;

-- Toutes les heures pile; la fonction n'envoie qu'à l'heure du rappel (heure du Québec,
-- donc correct à l'heure d'été comme à l'heure normale).
select cron.unschedule(jobid) from cron.job where jobname = 'rappels-repas';
select cron.schedule('rappels-repas', '0 * * * *', 'select public.envoyer_rappels()');

-- Ménage : sessions de plus d'un an et journal de plus de 6 mois
select cron.unschedule(jobid) from cron.job where jobname = 'menage-repas';
select cron.schedule('menage-repas', '30 3 * * 0',
  $$delete from public.sessions where cree < now() - interval '1 year';
    delete from public.journal where quand < now() - interval '6 months';$$);

-- ---------------------------------------------------------------------
--  Droits : l'app (rôle anon) n'appelle que les fonctions publiques
-- ---------------------------------------------------------------------
revoke execute on function _reglage(text), _maintenant(), _aujourdhui(), _heure_fr(timestamptz), _qui(uuid),
  _notifier(text, text, text, text, int), _choisir(membres, uuid), _verifier_emoji(text), envoyer_rappels(),
  _cle_plat(text), _plat_pour(text, text, text), _epicerie(), _epicerie_menage()
  from public, anon, authenticated;
revoke execute on function enregistrer_heure_souper(uuid, date, text) from public, authenticated;
revoke execute on function enregistrer_presence_maison(uuid, text, date, text, text) from public, authenticated;
grant execute on function list_membres(), connexion(text, text), deconnexion(uuid), donnees(uuid, date, date),
  ajouter_membre(uuid, text, text, text, boolean), supprimer_membre(uuid, text),
  enregistrer_heure_souper(uuid, date, text), enregistrer_presence_maison(uuid, text, date, text, text),
  enregistrer_presence(uuid, text, date, text, text), enregistrer_invite(uuid, uuid, date, text, text[], text[]),
  supprimer_invite(uuid, uuid), proposer_repas(uuid, date, text, text, boolean),
  proposer_repas_et_plat(uuid, date, text, text, text[], boolean), choisir_repas(uuid, uuid),
  retirer_choix(uuid, date), supprimer_suggestion(uuid, uuid), voter_repas(uuid, uuid), retirer_vote(uuid, date),
  enregistrer_plat(uuid, uuid, text, text, text[]), ajouter_plats(uuid, text[]), supprimer_plat(uuid, uuid),
  enregistrer_profil(uuid, text, text, text, text[], text[]), changer_nip(uuid, text), reinitialiser_nip(uuid, text),
  epicerie(uuid), epicerie_choisir_jours(uuid, date[], text), epicerie_cocher(uuid, text, boolean),
  epicerie_ajouter(uuid, text), epicerie_cocher_ajout(uuid, uuid, boolean), epicerie_supprimer_ajout(uuid, uuid),
  epicerie_terminee(uuid), epicerie_ordonner(uuid, text[])
  to anon;

-- Affiche le sujet ntfy des parents (à noter)
select valeur as sujet_ntfy_des_parents from reglages where cle = 'sujet_parents';
