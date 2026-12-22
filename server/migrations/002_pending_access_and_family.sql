-- People waiting for approval can log in to look around and fill in their profile.
alter table registrations add column photo_version int not null default 0;
update registrations set photo_version = 1 where photo is not null;

alter table sessions alter column member_id drop not null;
alter table sessions add column registration_id uuid references registrations (id) on delete cascade;
alter table sessions add check (num_nonnulls(member_id, registration_id) = 1);
create index on sessions (registration_id);

create table family_members (
  id uuid primary key default gen_random_uuid(),
  member_id uuid references members (id) on delete cascade,
  registration_id uuid references registrations (id) on delete cascade,
  name text not null,
  relation text,
  -- Kept after removal, so old attendance still shows who came.
  removed boolean not null default false,
  created_at timestamptz not null default now(),
  check (num_nonnulls(member_id, registration_id) = 1)
);
create index on family_members (member_id);
create index on family_members (registration_id);

-- "guests" stays the total number of people who came along; these are the family among them.
alter table attendance add column family_ids uuid[] not null default '{}';
alter table rsvps add column family_ids uuid[] not null default '{}';

alter table events drop constraint events_radius_m_check;
update events set radius_m = 200 where radius_m > 200;
alter table events alter radius_m set default 50;
alter table events add constraint events_radius_m_check check (radius_m between 30 and 200);
