// Version 1 is the baseline. Future migration steps must preserve existing data.
const _maximum = 9999999900;
const _quantityMaximum = 99999999;
const _datePattern = '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]';
const _timestamps =
    '''created_at INTEGER NOT NULL CHECK(typeof(created_at) = 'integer'),
updated_at INTEGER NOT NULL CHECK(typeof(updated_at) = 'integer')''';
String _text(String name, {bool optional = false, bool nonblank = false}) {
  final condition =
      "typeof($name) = 'text'${nonblank ? ' AND length(trim($name)) > 0' : ''}";
  return '$name TEXT ${optional ? 'CHECK($name IS NULL OR ($condition))' : 'NOT NULL CHECK($condition)'}';
}

String _date(String name) =>
    "$name TEXT NOT NULL CHECK(typeof($name) = 'text' AND length($name) = 10 AND $name GLOB '$_datePattern')";
String _enum(String name, String values) =>
    "$name TEXT NOT NULL CHECK(typeof($name) = 'text' AND $name IN ($values))";
String _integer(String name, int minimum, int maximum) =>
    "$name INTEGER NOT NULL CHECK(typeof($name) = 'integer' AND $name BETWEEN $minimum AND $maximum)";
String _foreign(String name, String table) =>
    "$name INTEGER NOT NULL REFERENCES $table(id) ON DELETE RESTRICT CHECK(typeof($name) = 'integer')";

final List<String> schemaV1 = List.unmodifiable([
  '''CREATE TABLE customers (
    id INTEGER PRIMARY KEY,
    ${_text('name', nonblank: true)}, ${_text('name_normalized')},
    ${_text('phone', optional: true)}, ${_text('phone_normalized', optional: true)},
    ${_text('address', optional: true)}, ${_text('notes', optional: true)}, $_timestamps,
    CHECK((phone IS NULL) = (phone_normalized IS NULL))
  )''',
  '''CREATE TABLE jobs (
    id INTEGER PRIMARY KEY, ${_foreign('customer_id', 'customers')},
    ${_text('title', nonblank: true)}, ${_text('title_normalized')},
    ${_text('description', optional: true)}, ${_date('job_date')},
    ${_enum('calculation_type', "'detailed', 'fixed'")},
    ${_enum('status', "'active', 'cancelled'")}, ${_text('notes', optional: true)},
    labor_amount INTEGER, fixed_amount INTEGER, $_timestamps,
    CHECK ((calculation_type = 'detailed' AND labor_amount IS NOT NULL AND
      typeof(labor_amount) = 'integer' AND labor_amount BETWEEN 0 AND $_maximum AND fixed_amount IS NULL)
      OR (calculation_type = 'fixed' AND labor_amount IS NULL AND fixed_amount IS NOT NULL AND
      typeof(fixed_amount) = 'integer' AND fixed_amount BETWEEN 1 AND $_maximum))
  )''',
  '''CREATE TABLE materials (
    id INTEGER PRIMARY KEY, ${_foreign('job_id', 'jobs')},
    ${_text('name')}, ${_text('name_normalized')},
    ${_integer('quantity_milli', 1, _quantityMaximum)}, ${_text('unit')},
    ${_integer('unit_price', 0, _maximum)}, $_timestamps,
    CHECK((quantity_milli * unit_price + 500) / 1000 <= $_maximum)
  )''',
  '''CREATE TABLE payments (
    id INTEGER PRIMARY KEY, ${_foreign('customer_id', 'customers')},
    ${_integer('amount', 1, _maximum)}, ${_date('payment_date')},
    ${_enum('payment_method', "'cash', 'bank_transfer', 'wallet', 'other'")},
    ${_text('notes', optional: true)}, $_timestamps
  )''',
  '''CREATE TABLE vault_transactions (
    id INTEGER PRIMARY KEY, ${_enum('type', "'deposit', 'withdrawal'")},
    ${_integer('amount', 1, _maximum)}, ${_text('category', optional: true)},
    ${_text('category_normalized', optional: true)}, ${_text('description', optional: true)},
    ${_date('transaction_date')}, ${_text('notes', optional: true)}, $_timestamps,
    CHECK((category IS NULL) = (category_normalized IS NULL))
  )''',
  '''CREATE TABLE settings (
    key TEXT PRIMARY KEY NOT NULL CHECK(typeof(key) = 'text'),
    value TEXT NOT NULL CHECK(typeof(value) = 'text')
  )''',
  for (final (table, column) in const [
    ('jobs', 'customer_id'),
    ('jobs', 'job_date'),
    ('jobs', 'status'),
    ('materials', 'job_id'),
    ('payments', 'customer_id'),
    ('payments', 'payment_date'),
    ('vault_transactions', 'transaction_date'),
    ('vault_transactions', 'type'),
    ('vault_transactions', 'category_normalized'),
  ])
    'CREATE INDEX idx_${table}_$column ON $table($column)',
  for (final (name, event) in const [
    ('prevent_material_on_fixed_insert', 'INSERT'),
    ('prevent_material_on_fixed_move', 'UPDATE OF job_id'),
  ])
    '''CREATE TRIGGER $name BEFORE $event ON materials
    WHEN EXISTS (SELECT 1 FROM jobs WHERE id=NEW.job_id AND calculation_type='fixed')
    BEGIN SELECT RAISE(ABORT, 'Fixed job cannot have materials'); END''',
  '''CREATE TRIGGER prevent_fixed_with_materials BEFORE UPDATE OF calculation_type ON jobs
    WHEN NEW.calculation_type='fixed' AND OLD.calculation_type<>'fixed'
      AND EXISTS (SELECT 1 FROM materials WHERE job_id=OLD.id)
    BEGIN SELECT RAISE(ABORT, 'Fixed job cannot have materials'); END''',
  '''CREATE TRIGGER vault_type_immutable BEFORE UPDATE OF type ON vault_transactions
    WHEN NEW.type<>OLD.type BEGIN SELECT RAISE(ABORT, 'Vault type cannot change'); END''',
  for (final table in const ['jobs', 'payments'])
    '''CREATE TRIGGER ${table}_customer_immutable BEFORE UPDATE OF customer_id ON $table
    WHEN NEW.customer_id<>OLD.customer_id BEGIN SELECT RAISE(ABORT, 'Customer cannot change'); END''',
  '''CREATE VIEW material_costs AS
    SELECT id, job_id, name, name_normalized, unit, quantity_milli,
      (quantity_milli * unit_price + 500) / 1000 AS cost
    FROM materials''',
  '''CREATE VIEW job_totals AS
    SELECT j.id, j.customer_id, j.job_date, j.created_at, j.status, j.calculation_type, j.labor_amount,
      CASE WHEN j.calculation_type='fixed' THEN j.fixed_amount
        WHEN COALESCE(m.cost,0) <= $_maximum - j.labor_amount THEN j.labor_amount + COALESCE(m.cost,0)
        ELSE NULL END AS total
    FROM jobs j LEFT JOIN (SELECT job_id, SUM(cost) AS cost FROM material_costs GROUP BY job_id) m ON m.job_id=j.id''',
  '''CREATE VIEW active_customer_jobs AS
    SELECT customer_id, SUM(total) AS total, COUNT(*) AS movement_count,
      SUM(CASE WHEN total IS NULL OR total <= 0 THEN 1 ELSE 0 END) AS invalid_count
    FROM job_totals WHERE status='active' GROUP BY customer_id''',
  '''CREATE VIEW customer_payment_totals AS
    SELECT customer_id, SUM(amount) AS total, COUNT(*) AS movement_count
    FROM payments GROUP BY customer_id''',
  '''CREATE VIEW customer_balances AS
    SELECT c.id AS customer_id,
      CASE WHEN COALESCE(j.invalid_count,0)=0 THEN COALESCE(j.total,0)-COALESCE(p.total,0) END AS balance,
      COALESCE(j.movement_count,0) AS active_job_count, COALESCE(p.movement_count,0) AS payment_count
    FROM customers c LEFT JOIN active_customer_jobs j ON j.customer_id=c.id
      LEFT JOIN customer_payment_totals p ON p.customer_id=c.id''',
  '''CREATE VIEW active_material_report AS
    SELECT m.name_normalized,m.unit,MIN(m.name) AS display_name,SUM(m.quantity_milli) AS quantity_milli,SUM(m.cost) AS total
    FROM material_costs m JOIN jobs j ON j.id=m.job_id WHERE j.status='active'
    GROUP BY m.name_normalized,m.unit''',
  '''CREATE VIEW active_work_report_by_date AS
    SELECT job_date, SUM(total) AS work_total,
      COALESCE(SUM(CASE WHEN calculation_type='detailed' THEN labor_amount ELSE 0 END),0) AS labor_total,
      SUM(CASE WHEN total IS NULL OR total<=0 THEN 1 ELSE 0 END) AS invalid_count,
      COUNT(*) AS job_count
    FROM job_totals WHERE status='active' GROUP BY job_date''',
  '''CREATE VIEW payment_report_by_date AS
    SELECT payment_date, SUM(amount) AS total, COUNT(*) AS movement_count
    FROM payments GROUP BY payment_date''',
  '''CREATE VIEW vault_report_by_date_category AS
    SELECT transaction_date,type,category_normalized,MIN(category) AS display_category,
      SUM(amount) AS total,COUNT(*) AS movement_count
    FROM vault_transactions GROUP BY transaction_date,type,category_normalized''',
  '''CREATE VIEW vault_type_totals AS SELECT type,SUM(amount) AS total FROM vault_transactions GROUP BY type''',
]);
