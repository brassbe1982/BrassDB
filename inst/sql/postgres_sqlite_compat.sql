-- BrassDB: SQLite compatibility functions for PostgreSQL.
-- Installed by brass_install_sqlite_compat() into schema brass_compat, which
-- goes on the search_path of legacy pools. They let SQL written for SQLite
-- (CAIMS) run unchanged while it is ported: date(), datetime(), time(),
-- strftime(), julianday(), ifnull(), instr(), group_concat(), typeof(),
-- last_insert_rowid(), printf(), scalar max()/min(), and a sqlite_master view.
-- Times follow SQLite: naive timestamps, 'now' is UTC, 'localtime' uses the
-- setting brass.local_tz (default 'UTC'; Ouagadougou is UTC+0).

CREATE SCHEMA IF NOT EXISTS brass_compat;

-- Parse a SQLite time value and apply its modifiers. NULL when it does not parse.
CREATE OR REPLACE FUNCTION brass_compat.sqlite_ts(val text, mods text[]) RETURNS timestamp
LANGUAGE plpgsql STABLE AS $$
DECLARE
  ts timestamp;
  m text;
  v text := btrim(val);
  n numeric;
  unit text;
  tz text := coalesce(nullif(current_setting('brass.local_tz', true), ''), 'UTC');
  numeric_input boolean := false;
BEGIN
  IF v IS NULL OR v = '' THEN RETURN NULL; END IF;
  IF lower(v) = 'now' THEN
    ts := (now() AT TIME ZONE 'UTC');
  ELSIF v ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
    numeric_input := true;
    n := v::numeric;
    IF 'unixepoch' = ANY (SELECT lower(btrim(x)) FROM unnest(mods) x) THEN
      ts := (to_timestamp(n::double precision) AT TIME ZONE 'UTC');
    ELSE
      ts := (timestamp '1970-01-01' + ((n - 2440587.5) * interval '1 day'));   -- Julian day number
    END IF;
  ELSIF v ~ '^\d{4}-\d{2}-\d{2}([ T]\d{2}:\d{2}(:\d{2}(\.\d+)?)?)?(Z|[+-]\d{2}:\d{2})?$' THEN
    BEGIN
      IF v ~ '(Z|[+-]\d{2}:\d{2})$' THEN
        ts := (replace(v, 'T', ' ')::timestamptz AT TIME ZONE 'UTC');
      ELSE
        ts := replace(v, 'T', ' ')::timestamp;
      END IF;
    EXCEPTION WHEN others THEN RETURN NULL;
    END;
  ELSIF v ~ '^\d{2}:\d{2}(:\d{2}(\.\d+)?)?$' THEN
    ts := ('2000-01-01 ' || v)::timestamp;
  ELSE
    RETURN NULL;
  END IF;
  IF mods IS NOT NULL THEN
    FOREACH m IN ARRAY mods LOOP
      m := lower(btrim(m));
      IF m IS NULL OR m = '' OR m = 'unixepoch' THEN CONTINUE;
      ELSIF m = 'localtime' THEN ts := (ts AT TIME ZONE 'UTC') AT TIME ZONE tz;
      ELSIF m = 'utc' THEN ts := (ts AT TIME ZONE tz) AT TIME ZONE 'UTC';
      ELSIF m = 'start of day' THEN ts := date_trunc('day', ts);
      ELSIF m = 'start of month' THEN ts := date_trunc('month', ts);
      ELSIF m = 'start of year' THEN ts := date_trunc('year', ts);
      ELSIF m ~ '^weekday [0-6]$' THEN
        ts := ts + (((substr(m, 9)::int - extract(dow FROM ts)::int + 7) % 7) * interval '1 day');
      ELSIF m ~ '^[+-]?\s*[0-9]+(\.[0-9]+)?\s+(day|days|hour|hours|minute|minutes|second|seconds|month|months|year|years)$' THEN
        n := (regexp_match(m, '^([+-]?\s*[0-9]+(\.[0-9]+)?)'))[1]::text::numeric;
        n := replace((regexp_match(m, '^([+-]?\s*[0-9.]+)'))[1], ' ', '')::numeric;
        unit := rtrim((regexp_match(m, '([a-z]+)$'))[1], 's');
        IF unit IN ('month', 'year') THEN
          ts := ts + (trunc(n)::int * ('1 ' || unit)::interval);
        ELSE
          ts := ts + (n * ('1 ' || unit)::interval);
        END IF;
      ELSE
        RETURN NULL;   -- unknown modifier: SQLite returns NULL too
      END IF;
    END LOOP;
  END IF;
  RETURN ts;
END $$;

-- text forms
CREATE OR REPLACE FUNCTION brass_compat.date(v text, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT to_char(brass_compat.sqlite_ts(v, mods), 'YYYY-MM-DD') $$;
CREATE OR REPLACE FUNCTION brass_compat.datetime(v text, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT to_char(brass_compat.sqlite_ts(v, mods), 'YYYY-MM-DD HH24:MI:SS') $$;
CREATE OR REPLACE FUNCTION brass_compat."time"(v text, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT to_char(brass_compat.sqlite_ts(v, mods), 'HH24:MI:SS') $$;
CREATE OR REPLACE FUNCTION brass_compat.julianday(v text, VARIADIC mods text[] DEFAULT '{}') RETURNS double precision
LANGUAGE sql STABLE AS $$ SELECT extract(epoch FROM brass_compat.sqlite_ts(v, mods))::double precision / 86400 + 2440587.5 $$;

-- numeric arguments (julian days, or unix seconds with 'unixepoch')
CREATE OR REPLACE FUNCTION brass_compat.date(v double precision, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT brass_compat.date(v::text, VARIADIC mods) $$;
CREATE OR REPLACE FUNCTION brass_compat.datetime(v double precision, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT brass_compat.datetime(v::text, VARIADIC mods) $$;
CREATE OR REPLACE FUNCTION brass_compat.julianday(v double precision, VARIADIC mods text[] DEFAULT '{}') RETURNS double precision
LANGUAGE sql STABLE AS $$ SELECT brass_compat.julianday(v::text, VARIADIC mods) $$;

-- strftime(format, value, modifiers...)
CREATE OR REPLACE FUNCTION brass_compat.strftime(fmt text, v text, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
  ts timestamp := brass_compat.sqlite_ts(v, mods);
  out text := '';
  i int := 1;
  c text;
BEGIN
  IF ts IS NULL OR fmt IS NULL THEN RETURN NULL; END IF;
  WHILE i <= length(fmt) LOOP
    c := substr(fmt, i, 1);
    IF c = '%' AND i < length(fmt) THEN
      i := i + 1; c := substr(fmt, i, 1);
      out := out || CASE c
        WHEN 'Y' THEN to_char(ts, 'YYYY')
        WHEN 'm' THEN to_char(ts, 'MM')
        WHEN 'd' THEN to_char(ts, 'DD')
        WHEN 'H' THEN to_char(ts, 'HH24')
        WHEN 'M' THEN to_char(ts, 'MI')
        WHEN 'S' THEN to_char(ts, 'SS')
        WHEN 'f' THEN to_char(ts, 'SS.MS')
        WHEN 'j' THEN to_char(ts, 'DDD')
        WHEN 'w' THEN extract(dow FROM ts)::int::text
        WHEN 'u' THEN extract(isodow FROM ts)::int::text
        WHEN 'W' THEN lpad((((extract(doy FROM ts)::int + 6 - ((extract(dow FROM ts)::int + 6) % 7)) / 7))::text, 2, '0')
        WHEN 's' THEN floor(extract(epoch FROM ts))::bigint::text
        WHEN 'J' THEN (extract(epoch FROM ts)::double precision / 86400 + 2440587.5)::text
        WHEN '%' THEN '%'
        ELSE '%' || c END;
    ELSE
      out := out || c;
    END IF;
    i := i + 1;
  END LOOP;
  RETURN out;
END $$;
CREATE OR REPLACE FUNCTION brass_compat.strftime(fmt text, v double precision, VARIADIC mods text[] DEFAULT '{}') RETURNS text
LANGUAGE sql STABLE AS $$ SELECT brass_compat.strftime(fmt, v::text, VARIADIC mods) $$;

-- small scalar functions
CREATE OR REPLACE FUNCTION brass_compat.ifnull(a anycompatible, b anycompatible) RETURNS anycompatible
LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(a, b) $$;
CREATE OR REPLACE FUNCTION brass_compat.instr(a text, b text) RETURNS integer
LANGUAGE sql IMMUTABLE AS $$ SELECT strpos(a, b) $$;
CREATE OR REPLACE FUNCTION brass_compat.max(a anycompatible, b anycompatible) RETURNS anycompatible
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN a IS NULL OR b IS NULL THEN NULL ELSE greatest(a, b) END $$;
CREATE OR REPLACE FUNCTION brass_compat.min(a anycompatible, b anycompatible) RETURNS anycompatible
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN a IS NULL OR b IS NULL THEN NULL ELSE least(a, b) END $$;
CREATE OR REPLACE FUNCTION brass_compat.last_insert_rowid() RETURNS bigint
LANGUAGE sql VOLATILE AS $$ SELECT lastval() $$;
CREATE OR REPLACE FUNCTION brass_compat.printf(fmt text, VARIADIC args text[] DEFAULT '{}') RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE out text := ''; i int := 1; k int := 1; spec text; m text[];
BEGIN
  WHILE i <= length(fmt) LOOP
    IF substr(fmt, i, 1) = '%' THEN
      m := regexp_match(substr(fmt, i), '^%(0?)(\d*)(?:\.(\d+))?([dsfi%])');
      IF m IS NULL THEN out := out || '%'; i := i + 1; CONTINUE; END IF;
      IF m[4] = '%' THEN out := out || '%';
      ELSIF m[4] IN ('d', 'i') THEN
        spec := trunc(args[k]::numeric)::bigint::text; k := k + 1;
        IF m[2] <> '' THEN spec := lpad(spec, m[2]::int, CASE WHEN m[1] = '0' THEN '0' ELSE ' ' END); END IF;
        out := out || spec;
      ELSIF m[4] = 'f' THEN
        spec := round(args[k]::numeric, coalesce(m[3], '6')::int)::text; k := k + 1;
        IF m[2] <> '' THEN spec := lpad(spec, m[2]::int, CASE WHEN m[1] = '0' THEN '0' ELSE ' ' END); END IF;
        out := out || spec;
      ELSE
        spec := coalesce(args[k], ''); k := k + 1;
        IF m[2] <> '' THEN spec := lpad(spec, m[2]::int, ' '); END IF;
        out := out || spec;
      END IF;
      i := i + length(m[1] || m[2] || coalesce('.' || m[3], '')) + 2;
    ELSE
      out := out || substr(fmt, i, 1); i := i + 1;
    END IF;
  END LOOP;
  RETURN out;
END $$;

CREATE OR REPLACE FUNCTION brass_compat.typeof(x anyelement) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN x IS NULL THEN 'null'
              WHEN pg_typeof(x) IN ('smallint'::regtype, 'integer'::regtype, 'bigint'::regtype, 'boolean'::regtype) THEN 'integer'
              WHEN pg_typeof(x) IN ('real'::regtype, 'double precision'::regtype, 'numeric'::regtype) THEN 'real'
              WHEN pg_typeof(x) = 'bytea'::regtype THEN 'blob'
              ELSE 'text' END $$;
CREATE OR REPLACE FUNCTION brass_compat.typeof(x text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN x IS NULL THEN 'null' ELSE 'text' END $$;

-- group_concat(x [, separator])
CREATE OR REPLACE FUNCTION brass_compat.group_concat_step(state text, x anyelement, sep text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN x IS NULL THEN state WHEN state IS NULL THEN x::text ELSE state || sep || x::text END $$;
CREATE OR REPLACE FUNCTION brass_compat.group_concat_step(state text, x anyelement) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.group_concat_step(state, x, ',') $$;
DROP AGGREGATE IF EXISTS brass_compat.group_concat(anyelement);
DROP AGGREGATE IF EXISTS brass_compat.group_concat(anyelement, text);
CREATE AGGREGATE brass_compat.group_concat(anyelement) (SFUNC = brass_compat.group_concat_step, STYPE = text);
CREATE AGGREGATE brass_compat.group_concat(anyelement, text) (SFUNC = brass_compat.group_concat_step, STYPE = text);

-- sqlite_master over the current schema's tables, views and indexes
CREATE OR REPLACE VIEW brass_compat.sqlite_master AS
  SELECT CASE c.relkind WHEN 'r' THEN 'table' WHEN 'p' THEN 'table' WHEN 'v' THEN 'view' WHEN 'i' THEN 'index' END::text AS type,
         c.relname::text AS name,
         coalesce(t.relname, c.relname)::text AS tbl_name,
         0 AS rootpage,
         NULL::text AS sql
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = current_schema()
  LEFT JOIN pg_index ix ON ix.indexrelid = c.oid
  LEFT JOIN pg_class t ON t.oid = ix.indrelid
  WHERE c.relkind IN ('r', 'p', 'v', 'i');

-- round(x, n) on double precision (PostgreSQL has it for numeric only)
CREATE OR REPLACE FUNCTION brass_compat.round(x double precision, n integer) RETURNS double precision
LANGUAGE sql IMMUTABLE AS $$ SELECT round(x::numeric, n)::double precision $$;
-- substr with SQLite's rules: a negative start counts from the end; numbers
-- are converted to text first
CREATE OR REPLACE FUNCTION brass_compat.substr(x text, s integer, l integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN x IS NULL OR s IS NULL OR l IS NULL THEN NULL
    WHEN l < 0 THEN pg_catalog.substr(x, greatest((CASE WHEN s < 0 THEN length(x) + s + 1 ELSE s END) + l, 1),
                                      least(-l, (CASE WHEN s < 0 THEN length(x) + s + 1 ELSE s END) - 1))
    ELSE pg_catalog.substr(x, CASE WHEN s < 0 THEN length(x) + s + 1 ELSE s END, l) END $$;
CREATE OR REPLACE FUNCTION brass_compat.substr(x text, s integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT pg_catalog.substr(x, CASE WHEN s < 0 THEN length(x) + s + 1 ELSE s END) $$;
CREATE OR REPLACE FUNCTION brass_compat.substr(x bigint, s integer, l integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.substr(x::text, s, l) $$;
CREATE OR REPLACE FUNCTION brass_compat.substr(x bigint, s integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.substr(x::text, s) $$;
CREATE OR REPLACE FUNCTION brass_compat.substr(x double precision, s integer, l integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.substr(x::text, s, l) $$;
CREATE OR REPLACE FUNCTION brass_compat.substr(x double precision, s integer) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.substr(x::text, s) $$;

-- SUM(a = b): SQLite comparisons are 0/1 numbers
CREATE OR REPLACE FUNCTION brass_compat.bool_sum_step(state bigint, x boolean) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN x IS NULL THEN state ELSE coalesce(state, 0) + x::int END $$;
DROP AGGREGATE IF EXISTS brass_compat.sum(boolean);
CREATE AGGREGATE brass_compat.sum(boolean) (SFUNC = brass_compat.bool_sum_step, STYPE = bigint);

-- arithmetic on text, as SQLite reads the number at the start of a text value
CREATE OR REPLACE FUNCTION brass_compat.text_num(x text) RETURNS double precision
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN x IS NULL THEN NULL
    ELSE coalesce(substring(x FROM '^\s*([-+]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][-+]?[0-9]+)?)')::double precision, 0) END $$;
CREATE OR REPLACE FUNCTION brass_compat.text_plus(a text, b double precision) RETURNS double precision
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.text_num(a) + b $$;
CREATE OR REPLACE FUNCTION brass_compat.text_minus(a text, b double precision) RETURNS double precision
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.text_num(a) - b $$;
DROP OPERATOR IF EXISTS brass_compat.+ (text, double precision);
DROP OPERATOR IF EXISTS brass_compat.- (text, double precision);
CREATE OPERATOR brass_compat.+ (LEFTARG = text, RIGHTARG = double precision, FUNCTION = brass_compat.text_plus);
CREATE OPERATOR brass_compat.- (LEFTARG = text, RIGHTARG = double precision, FUNCTION = brass_compat.text_minus);

-- printf with number arguments (all of one type)
CREATE OR REPLACE FUNCTION brass_compat.printf(fmt text, VARIADIC args anycompatiblearray) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT brass_compat.printf(fmt, VARIADIC args::text[]) $$;
