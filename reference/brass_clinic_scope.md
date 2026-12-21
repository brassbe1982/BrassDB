# Add clinic scoping to tables

For each table: adds `clinic_id` (existing rows get `existing`), an
index on it, and on PostgreSQL turns on row-level security with one
policy, `brass_clinic`, for reads and writes. Run it as the tables'
owner, from a migration. Running it again changes nothing.

## Usage

``` r
brass_clinic_scope(
  tables,
  existing = 1L,
  column = "clinic_id",
  pool = "default"
)

brass_clinic_scope_sql(
  tables,
  existing = 1L,
  column = "clinic_id",
  engine = "postgres"
)
```

## Arguments

- tables:

  Table names.

- existing:

  Clinic given to the rows already in the tables.

- column:

  Column name, `"clinic_id"` by default.

- pool:

  Pool name.

- engine:

  `"postgres"` or `"sqlite"`.

## Value

`brass_clinic_scope()`: the tables scoped, invisibly.
`brass_clinic_scope_sql()`: a character vector of statements.

## Details

`brass_clinic_scope_sql()` returns the statements without running them,
for a migration file or a review.

## Examples

``` r
brass_clinic_scope_sql("patients", existing = 1)
#> [1] "ALTER TABLE \"patients\" ADD COLUMN IF NOT EXISTS \"clinic_id\" integer NOT NULL DEFAULT 1"                                                                                                                                 
#> [2] "ALTER TABLE \"patients\" ALTER COLUMN \"clinic_id\" SET DEFAULT NULLIF(current_setting('brass.clinic_id', true), '')::integer"                                                                                              
#> [3] "CREATE INDEX IF NOT EXISTS \"idx_patients_clinic_id\" ON \"patients\" (\"clinic_id\")"                                                                                                                                      
#> [4] "ALTER TABLE \"patients\" ENABLE ROW LEVEL SECURITY"                                                                                                                                                                         
#> [5] "DROP POLICY IF EXISTS brass_clinic ON \"patients\""                                                                                                                                                                         
#> [6] "CREATE POLICY brass_clinic ON \"patients\" USING (\"clinic_id\" = NULLIF(current_setting('brass.clinic_id', true), '')::integer) WITH CHECK (\"clinic_id\" = NULLIF(current_setting('brass.clinic_id', true), '')::integer)"
```
