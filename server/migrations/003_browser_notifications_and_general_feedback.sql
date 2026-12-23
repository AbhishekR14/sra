-- Feedback without an event is about the association in general.
alter table feedback alter column event_id drop not null;
create index on feedback (created_at desc);

-- Browsers that agreed to show notifications.
create table browsers (
  endpoint text primary key,
  p256dh text not null,
  auth text not null,
  member_id uuid not null references members (id) on delete cascade,
  updated_at timestamptz not null default now()
);
create index on browsers (member_id);

-- Values the server creates for itself, such as the key that signs browser notifications.
create table settings (
  key text primary key,
  value jsonb not null
);
