-- Activity that would show an admin who the main admins are. Only main admins see it.
alter table activity_log add column main_only boolean not null default false;

update activity_log set main_only = true
where action ~ '^Changed .* to (member|admin|main admin)$'
   or action ~ '^Proposed .* as main admin$'
   or action ~ '^(Withdrew|Rejected) the proposal of '
   -- Admins cannot change each other or approve their own tag, so these by a main admin may give them away.
   or (action ~ '^(Edited member|Reset PIN of|Approved tag|Rejected tag) '
       and actor_id in (select id from members where role = 'main_admin'));
