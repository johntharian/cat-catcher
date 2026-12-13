# Public map: Supabase setup

The public map uses the Supabase project `https://tbzfnxhtlnaszynvrskd.supabase.co`.
You do these steps once in the Supabase dashboard. Until the anon key is in
`Config/Supabase.xcconfig`, the app builds and works as before, with the public map switched off.

## 1. Create the database

1. Dashboard → **SQL Editor** → **New query**.
2. Paste the whole of `supabase/migrations/0001_public_map.sql` and press **Run**.
   It creates the tables, row-level security, the `cat-images` storage bucket and its
   policies. Running it again is safe.
3. Check **Table Editor**: `profiles`, `public_cats`, `public_sightings`, `reports`, `blocks`
   exist, each marked "RLS enabled". Check **Storage**: a public bucket `cat-images`.

## 2. Turn on anonymous sign-ins

Dashboard → **Authentication** → **Sign In / Providers** (or **Providers** → **Email** on older
dashboards) → turn on **Allow anonymous sign-ins** → **Save**.

The app signs in anonymously the first time it needs the server. There is no visible sign-in.

Optional: under **Authentication → Attack Protection**, turn on CAPTCHA only if abuse
appears. The app does not support it yet.

## 3. Put the anon key into the app

1. Dashboard → **Project Settings** → **API** (or **API Keys**). Copy the **anon public** key
   (the legacy `eyJ...` key, or the newer `sb_publishable_...` key). Never use the
   `service_role` / secret key.
2. In the repo: `cp Config/Supabase.example.xcconfig Config/Supabase.xcconfig`
3. Paste the key after `SUPABASE_ANON_KEY = ` in `Config/Supabase.xcconfig`. Leave the URL line
   as it is (the `$()` stops xcconfig reading `//` as a comment).
4. `xcodegen generate`, then build. `Config/Supabase.xcconfig` is gitignored.

## 4. Get a phone notification for each report

1. Install the **ntfy** app on your phone and subscribe to a topic with a long random name,
   for example `catcatcher-reports-7f3k2q9x` (anyone who knows the name can read it).
2. Dashboard → **Database** → **Webhooks** (enable webhooks if asked) → **Create a new hook**:
   - Name: `report-notify`
   - Table: `public.reports`, Events: **Insert**
   - Type: **HTTP Request**, Method: **POST**
   - URL: `https://ntfy.sh/<your-secret-topic>`
   - Create.
3. Each new report now arrives on your phone as a notification (the body is the JSON row).

## Moderation

Do these in **Table Editor** or the **SQL Editor** (both bypass the app's restrictions).

See recent reports:

```sql
select r.created_at, r.reason, c.name, p.display_name, r.owner_id, r.cat_id, c.hidden
from reports r
left join public_cats c on c.owner_id = r.owner_id and c.id = r.cat_id
left join profiles p on p.id = r.owner_id
order by r.created_at desc;
```

Three reports from different people hide a cat automatically. Reports are kept even if the
owner deletes the cat (`name` is then empty above), so deleting and re-sharing the same cat
brings it back hidden.

**Hide a cat by hand:**

```sql
update public_cats set hidden = true where owner_id = '<owner_id>' and id = '<cat_id>';
```

**Unhide a cat.** First delete its reports: while three or more remain, the cat is hidden
again the next time it is reported or re-shared.

```sql
delete from reports where owner_id = '<owner_id>' and cat_id = '<cat_id>';
update public_cats set hidden = false where owner_id = '<owner_id>' and id = '<cat_id>';
```

**Ban a user** (all their cats disappear from everyone else's map; they still see their own):

```sql
update profiles set banned = true where display_name ilike '<name>';
```

Unban with `banned = false`.

**If someone's cats are stuck on the map.** If a phone loses its sign-in (rare), it can no
longer change or remove the cats it shared before; the app asks the person to contact you and
shows a reference id in Settings. That id is the old `owner_id` (or look it up with
`select id from profiles where display_name ilike '<name>';`). Delete their cats (their
sightings go with them):

```sql
delete from public_cats where owner_id = '<owner_id>';
```

Then in **Storage** → `cat-images`, delete the folder `<owner_id>/` (their photos and
stickers). To also free their old display name, delete the profile instead, which removes
the cats too: `delete from profiles where id = '<owner_id>';`.

## Free plan pausing

A free Supabase project pauses after about a week without activity. While it is paused the
app shows "Can't reach the public map right now" and keeps everything local; shares wait and
retry. To restore it: open the dashboard, select the project, and press **Restore project**
(it takes a few minutes). Data is kept while paused. A paused project that is not restored
for a long time (90 days) can no longer be restored from the dashboard, so restore it
when you get the email.
