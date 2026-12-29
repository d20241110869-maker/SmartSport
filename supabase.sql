create table profiles(id uuid primary key references auth.users on delete cascade,
  name text not null, role text not null default 'student' check(role in('student','staff')));
create table equipment(id serial primary key, name text unique not null, category text not null,
  total int not null default 10 check(total>=0));
create table reservations(id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles, equipment_id int not null references equipment,
  qty int not null check(qty between 1 and 5), due date not null,
  status text not null default 'pending' check(status in('pending','approved','collected','returned','rejected','cancelled')),
  code text not null default upper(substr(md5(gen_random_uuid()::text),1,8)),
  created_at timestamptz default now());

create function new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin insert into profiles(id,name) values(new.id,coalesce(new.raw_user_meta_data->>'name',split_part(new.email,'@',1))); return new; end $$;
create trigger on_user after insert on auth.users for each row execute function new_user();

create function is_staff() returns boolean language sql stable security definer set search_path=public as
$$ select exists(select 1 from profiles where id=auth.uid() and role='staff') $$;

alter table profiles enable row level security;
alter table equipment enable row level security;
alter table reservations enable row level security;
create policy p_read on profiles for select to authenticated using(id=auth.uid() or is_staff());
create policy e_read on equipment for select to authenticated using(true);
create policy e_staff on equipment for all to authenticated using(is_staff()) with check(is_staff());
create policy r_read on reservations for select to authenticated using(user_id=auth.uid() or is_staff());

create function stock() returns table(equipment_id int, used bigint) language sql stable security definer set search_path=public as
$$ select equipment_id, sum(qty) from reservations where status in('pending','approved','collected') group by 1 $$;

create function book(p_item int, p_qty int, p_due date) returns void language plpgsql security definer set search_path=public as $$
declare t int; u int;
begin
  if auth.uid() is null then raise exception 'Sila log masuk'; end if;
  if p_due < (now() at time zone 'Asia/Kuala_Lumpur')::date then raise exception 'Tarikh tidak sah'; end if;
  select total into t from equipment where id=p_item for update;
  select coalesce(sum(qty),0) into u from reservations where equipment_id=p_item and status in('pending','approved','collected');
  if t is null or p_qty > t-u then raise exception 'Stok tidak mencukupi'; end if;
  insert into reservations(user_id,equipment_id,qty,due) values(auth.uid(),p_item,p_qty,p_due);
end $$;

create function set_status(p_id uuid, p_status text) returns void language plpgsql security definer set search_path=public as $$
declare r reservations;
begin
  select * into r from reservations where id=p_id for update;
  if not coalesce(
     (is_staff() and ((r.status='pending' and p_status in('approved','rejected'))
       or (r.status='approved' and p_status='collected') or (r.status='collected' and p_status='returned')))
     or (r.user_id=auth.uid() and r.status='pending' and p_status='cancelled'), false)
  then raise exception 'Tindakan tidak dibenarkan'; end if;
  update reservations set status=p_status where id=p_id;
end $$;

revoke execute on function stock(), book(int,int,date), set_status(uuid,text) from public, anon;
grant execute on function stock(), book(int,int,date), set_status(uuid,text) to authenticated;

insert into equipment(category,name)
select c, unnest(string_to_array(n,',')) from (values
('Bola','Bola sepak,Bola futsal,Bola tampar,Bola jaring,Bola keranjang,Bola ragbi,Bola baling,Bola sepak takraw,Bola ping pong,Bola lisut'),
('Raket & Jaring','Raket badminton,Bulu tangkis,Jaring badminton,Bet ping pong,Jaring ping pong,Raket tenis,Bola tenis,Jaring tenis'),
('Latihan','Kon latihan,Skitel,Tangga ketangkasan,Halangan mini,Tali skipping,Resistance band,Gelung rotan (hoop),Bola gimnastik,Tali tarik'),
('Gimnastik & Lain','Gelang gimnastik,Peti lombol,Bangku gimnastik,Tali gimnastik,Kayu hoki,Bola hoki,Kayu kriket,Bola kriket,Kayu golf,Bola golf')
) v(c,n);

-- AKAUN DEMO: cipta dahulu di Authentication > Users > Add user (Auto Confirm):
--   student@demo.com  dan  staff@demo.com  (pilih kata laluan sendiri)
-- Kemudian jalankan:
-- update profiles set role='staff', name='Staf Sukan' where id=(select id from auth.users where email='staff@demo.com');
-- update profiles set name='Pelajar Demo' where id=(select id from auth.users where email='student@demo.com');
