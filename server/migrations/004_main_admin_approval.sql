-- Set while a main admin's proposal to make this person a main admin waits for another main admin.
alter table members add column main_admin_requested_by uuid references members (id) on delete set null;
