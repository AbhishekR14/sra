-- People allow notifications while registering, so their phone or browser is kept until an admin approves them.
alter table devices alter column member_id drop not null;
alter table devices add column registration_id uuid references registrations (id) on delete cascade;
alter table devices add check (num_nonnulls(member_id, registration_id) = 1);
create index on devices (registration_id);

alter table browsers alter column member_id drop not null;
alter table browsers add column registration_id uuid references registrations (id) on delete cascade;
alter table browsers add check (num_nonnulls(member_id, registration_id) = 1);
create index on browsers (registration_id);
