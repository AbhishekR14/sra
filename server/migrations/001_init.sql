create table members (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text unique,
  photo bytea,
  photo_type text,
  photo_version int not null default 0,
  tag text,
  requested_tag text,
  role text not null default 'member' check (role in ('member', 'admin', 'main_admin')),
  status text not null default 'active' check (status in ('active', 'left')),
  pin_hash text,
  must_change_pin boolean not null default false,
  joined_on date, -- empty for long-time members: every event counts for them
  created_at timestamptz not null default now()
);

-- Sign-ups wait here until an admin confirms the person belongs to the association.
create table registrations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text not null unique,
  photo bytea,
  photo_type text,
  requested_tag text,
  pin_hash text not null,
  created_at timestamptz not null default now()
);

create table sessions (
  token_hash text primary key,
  member_id uuid not null references members (id) on delete cascade,
  created_at timestamptz not null default now()
);
create index on sessions (member_id);

create table devices (
  token text primary key,
  member_id uuid not null references members (id) on delete cascade,
  updated_at timestamptz not null default now()
);

create table events (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text not null default '',
  venue text not null default '',
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  lat double precision,
  lng double precision,
  radius_m int not null default 150 check (radius_m between 30 and 2000),
  checkin_code text not null,
  remind boolean not null default true,
  cancelled boolean not null default false,
  created_by uuid references members (id) on delete set null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check ((lat is null) = (lng is null))
);
create index on events (starts_at);

create table attendance (
  event_id uuid not null references events (id),
  member_id uuid not null references members (id),
  guests int not null default 0 check (guests between 0 and 50),
  guest_names text[] not null default '{}',
  method text not null check (method in ('admin', 'qr')),
  marked_by uuid references members (id) on delete set null,
  marked_at timestamptz not null default now(),
  primary key (event_id, member_id)
);
create index on attendance (member_id);

create table rsvps (
  event_id uuid not null references events (id) on delete cascade,
  member_id uuid not null references members (id) on delete cascade,
  coming boolean not null,
  guests int not null default 0 check (guests between 0 and 50),
  guest_names text[] not null default '{}',
  updated_at timestamptz not null default now(),
  primary key (event_id, member_id)
);

create table feedback (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events (id),
  member_id uuid not null references members (id),
  kind text not null check (kind in ('feedback', 'complaint')),
  message text not null,
  created_at timestamptz not null default now()
);
create index on feedback (event_id);

create table notices (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  event_id uuid references events (id) on delete cascade,
  created_by uuid references members (id) on delete set null,
  reminder_key text unique,
  created_at timestamptz not null default now()
);
create index on notices (created_at desc);

create table activity_log (
  id bigint generated always as identity primary key,
  actor_id uuid references members (id) on delete set null,
  action text not null,
  created_at timestamptz not null default now()
);

create table rate_limits (
  key text primary key,
  count int not null,
  reset_at timestamptz not null
);
