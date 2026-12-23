-- When members may mark their own attendance: minutes before the start and after the end of the event.
-- Below zero means after the start, or before the end.
alter table events add column checkin_before_min int not null default 60;
alter table events add column checkin_after_min int not null default 60;
