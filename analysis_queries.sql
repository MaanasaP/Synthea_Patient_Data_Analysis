/* SYNTHEA ANALYSIS QUERIES (SQL Server). Synthetic data: results are for practice, not real clinical findings.
   Run one query at a time (highlight it and press F5).
   Join keys: patients.Id = <table>.PATIENT (claims: PATIENTID)
              encounters.Id = <table>.ENCOUNTER (claims: APPOINTMENTID)
   Aggregate one-to-many tables BEFORE joining two of them, or rows multiply and totals inflate. */

/* ===== SECTION 1: DATA CHECKS ===== */

-- 1.1 Row count of every table (confirms the load worked)
SELECT 'patients' AS table_name, COUNT(*) AS total_rows FROM patients
UNION ALL SELECT 'encounters', COUNT(*) FROM encounters
UNION ALL SELECT 'conditions', COUNT(*) FROM conditions
UNION ALL SELECT 'medications', COUNT(*) FROM medications
UNION ALL SELECT 'observations', COUNT(*) FROM observations
UNION ALL SELECT 'procedures', COUNT(*) FROM procedures
UNION ALL SELECT 'allergies', COUNT(*) FROM allergies
UNION ALL SELECT 'careplans', COUNT(*) FROM careplans
UNION ALL SELECT 'claims', COUNT(*) FROM claims
UNION ALL SELECT 'claims_transactions', COUNT(*) FROM claims_transactions
UNION ALL SELECT 'devices', COUNT(*) FROM devices
UNION ALL SELECT 'imaging_studies', COUNT(*) FROM imaging_studies
UNION ALL SELECT 'immunizations', COUNT(*) FROM immunizations
UNION ALL SELECT 'organizations', COUNT(*) FROM organizations
UNION ALL SELECT 'payer_transitions', COUNT(*) FROM payer_transitions
UNION ALL SELECT 'payers', COUNT(*) FROM payers
UNION ALL SELECT 'providers', COUNT(*) FROM providers
UNION ALL SELECT 'supplies', COUNT(*) FROM supplies;

-- 1.2 Encounters with no matching patient (should return 0)
SELECT COUNT(*) AS orphan_encounters
FROM encounters e
LEFT JOIN patients p ON p.Id = e.PATIENT
WHERE p.Id IS NULL;

/* ===== SECTION 2: IMPORTANT JOINS WITH FILTERS ===== */

-- 2.1 Encounter overview: patient, provider, organization, payer (emergency visits only)
SELECT e.Id AS encounter_id, e.[START], p.[FIRST], p.[LAST], pr.NAME AS provider,
       o.NAME AS organization, py.NAME AS payer, e.DESCRIPTION, e.TOTAL_CLAIM_COST
FROM encounters e
JOIN patients p       ON p.Id = e.PATIENT
JOIN providers pr     ON pr.Id = e.PROVIDER
JOIN organizations o  ON o.Id = e.ORGANIZATION
JOIN payers py        ON py.Id = e.PAYER
WHERE e.ENCOUNTERCLASS = 'emergency'
ORDER BY e.[START] DESC;

-- 2.2 Active conditions for living patients (STOP is empty = ongoing)
SELECT p.Id, p.[FIRST], p.[LAST], c.DESCRIPTION, c.[START]
FROM patients p
JOIN conditions c ON c.PATIENT = p.Id
WHERE c.[STOP] IS NULL AND p.DEATHDATE IS NULL
  AND c.DESCRIPTION LIKE '%(disorder)'        -- drops social "findings" such as employment status
ORDER BY p.[LAST], c.[START];

-- 2.3 Current medications and the reason for each
SELECT p.[FIRST], p.[LAST], m.DESCRIPTION AS medication, m.REASONDESCRIPTION, m.[START]
FROM medications m
JOIN patients p ON p.Id = m.PATIENT
WHERE m.[STOP] IS NULL AND p.DEATHDATE IS NULL
ORDER BY p.[LAST];

-- 2.4 Procedures done during inpatient stays
SELECT p.[FIRST], p.[LAST], e.[START] AS admitted, pc.DESCRIPTION AS [procedure], pc.BASE_COST
FROM procedures pc
JOIN encounters e ON e.Id = pc.ENCOUNTER
JOIN patients p   ON p.Id = pc.PATIENT
WHERE e.ENCOUNTERCLASS = 'inpatient'
ORDER BY admitted;

-- 2.5 Abnormal HbA1c results (6.5 percent or higher is the usual diabetes threshold)
SELECT p.[FIRST], p.[LAST], o.[DATE], TRY_CAST(o.VALUE AS FLOAT) AS hba1c
FROM observations o
JOIN patients p ON p.Id = o.PATIENT
WHERE o.CODE = '4548-4' AND TRY_CAST(o.VALUE AS FLOAT) >= 6.5
ORDER BY hba1c DESC;

-- 2.6 Medication allergies (safety check)
SELECT p.[FIRST], p.[LAST], a.DESCRIPTION AS allergy, a.DESCRIPTION1 AS reaction, a.SEVERITY1
FROM allergies a
JOIN patients p ON p.Id = a.PATIENT
WHERE a.CATEGORY = 'medication' AND a.[STOP] IS NULL;

-- 2.7 Open care plans
SELECT p.[FIRST], p.[LAST], cp.DESCRIPTION AS care_plan, cp.REASONDESCRIPTION, cp.[START]
FROM careplans cp
JOIN patients p ON p.Id = cp.PATIENT
WHERE cp.[STOP] IS NULL;

-- 2.8 Immunizations given in the last 2 years
SELECT p.[FIRST], p.[LAST], i.DESCRIPTION AS vaccine, i.[DATE]
FROM immunizations i
JOIN patients p ON p.Id = i.PATIENT
WHERE i.[DATE] >= DATEADD(YEAR, -2, GETDATE())
ORDER BY i.[DATE] DESC;

-- 2.9 Imaging by patient (one study has many rows, so use DISTINCT)
SELECT DISTINCT i.Id AS study_id, p.[FIRST], p.[LAST], i.[DATE], i.MODALITY_DESCRIPTION, i.BODYSITE_DESCRIPTION
FROM imaging_studies i
JOIN patients p ON p.Id = i.PATIENT
ORDER BY i.[DATE] DESC;

-- 2.10 Devices not yet removed
SELECT p.[FIRST], p.[LAST], d.DESCRIPTION AS device, d.[START], d.UDI
FROM devices d
JOIN patients p ON p.Id = d.PATIENT
WHERE d.[STOP] IS NULL;

-- 2.11 Supplies used, by encounter type
SELECT e.ENCOUNTERCLASS, s.DESCRIPTION AS supply, SUM(s.QUANTITY) AS total_quantity
FROM supplies s
JOIN encounters e ON e.Id = s.ENCOUNTER
GROUP BY e.ENCOUNTERCLASS, s.DESCRIPTION
ORDER BY total_quantity DESC;

-- 2.12 Claims still being billed, with patient and provider
SELECT c.Id AS claim_id, p.[FIRST], p.[LAST], pr.NAME AS provider, c.SERVICEDATE, c.STATUS1,
       c.OUTSTANDING1, c.OUTSTANDINGP
FROM claims c
JOIN patients p   ON p.Id = c.PATIENTID
JOIN providers pr ON pr.Id = c.PROVIDERID
WHERE c.STATUS1 = 'BILLED';

-- 2.13 Charges and payments for those claims
SELECT c.Id AS claim_id, t.[TYPE], t.AMOUNT, t.PAYMENTS, t.METHOD, t.FROMDATE, t.NOTES
FROM claims c
JOIN claims_transactions t ON t.CLAIMID = c.Id
WHERE c.STATUS1 = 'BILLED'
ORDER BY c.Id, t.CHARGEID;

-- 2.14 Insurance history of living patients (current coverage)
SELECT p.[FIRST], p.[LAST], py.NAME AS payer, pt.START_DATE, pt.END_DATE
FROM payer_transitions pt
JOIN patients p ON p.Id = pt.PATIENT
JOIN payers py  ON py.Id = pt.PAYER
WHERE p.DEATHDATE IS NULL AND GETDATE() BETWEEN pt.START_DATE AND pt.END_DATE;

/* ===== SECTION 3: ANALYSIS ===== */

-- 3.1 Patients by age group and gender (living). Age is adjusted for birthdays not yet reached
WITH ages AS (
    SELECT GENDER,
           DATEDIFF(YEAR, BIRTHDATE, GETDATE())
           - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, BIRTHDATE, GETDATE()), BIRTHDATE) > GETDATE() THEN 1 ELSE 0 END AS age
    FROM patients
    WHERE DEATHDATE IS NULL
), grouped AS (
    SELECT GENDER,
           CASE WHEN age < 18 THEN '0-17' WHEN age < 40 THEN '18-39'
                WHEN age < 65 THEN '40-64' ELSE '65+' END AS age_group
    FROM ages
)
SELECT age_group, GENDER, COUNT(*) AS patients
FROM grouped
GROUP BY age_group, GENDER
ORDER BY age_group, GENDER;

-- 3.2 Most common disorders, counted by patients rather than repeat episodes
SELECT TOP 10 DESCRIPTION, COUNT(DISTINCT PATIENT) AS patients, COUNT(*) AS episodes
FROM conditions
WHERE DESCRIPTION LIKE '%(disorder)'
GROUP BY DESCRIPTION
ORDER BY patients DESC;

-- 3.3 Visit volume and cost by encounter type
SELECT ENCOUNTERCLASS, COUNT(*) AS visits,
       ROUND(AVG(TOTAL_CLAIM_COST), 2) AS avg_cost,
       ROUND(SUM(TOTAL_CLAIM_COST), 2) AS total_cost,
       ROUND(SUM(TOTAL_CLAIM_COST - PAYER_COVERAGE), 2) AS not_covered
FROM encounters
GROUP BY ENCOUNTERCLASS
ORDER BY total_cost DESC;

-- 3.4 Encounters per year for the last 10 years (trend)
SELECT YEAR([START]) AS yr, COUNT(*) AS visits, COUNT(DISTINCT PATIENT) AS patients
FROM encounters
WHERE [START] >= DATEADD(YEAR, -10, GETDATE())
GROUP BY YEAR([START])
ORDER BY yr;

-- 3.5 Inpatient readmissions within 30 days of discharge
WITH stays AS (
    SELECT PATIENT, [STOP],
           LEAD([START]) OVER (PARTITION BY PATIENT ORDER BY [START]) AS next_start
    FROM encounters
    WHERE ENCOUNTERCLASS = 'inpatient'
)
SELECT COUNT(*) AS inpatient_stays,
       SUM(CASE WHEN DATEDIFF(DAY, [STOP], next_start) BETWEEN 0 AND 30 THEN 1 ELSE 0 END) AS readmissions,
       ROUND(100.0 * SUM(CASE WHEN DATEDIFF(DAY, [STOP], next_start) BETWEEN 0 AND 30 THEN 1 ELSE 0 END)
             / NULLIF(COUNT(*), 0), 1) AS readmission_pct
FROM stays;

-- 3.6 Highest-cost patients (each table is totalled first to avoid double counting)
-- Encounter cost and medication cost are shown separately on purpose
WITH enc AS (SELECT PATIENT, COUNT(*) AS visits, SUM(TOTAL_CLAIM_COST) AS encounter_cost
             FROM encounters GROUP BY PATIENT),
     med AS (SELECT PATIENT, SUM(TOTALCOST) AS medication_cost FROM medications GROUP BY PATIENT)
SELECT TOP 10 p.[FIRST], p.[LAST], enc.visits, enc.encounter_cost,
       COALESCE(med.medication_cost, 0) AS medication_cost
FROM patients p
JOIN enc ON enc.PATIENT = p.Id
LEFT JOIN med ON med.PATIENT = p.Id
ORDER BY enc.encounter_cost DESC;

-- 3.7 Top medications by total cost
SELECT TOP 10 DESCRIPTION, COUNT(DISTINCT PATIENT) AS patients,
       SUM(DISPENSES) AS dispenses, ROUND(SUM(TOTALCOST), 2) AS total_cost
FROM medications
GROUP BY DESCRIPTION
ORDER BY total_cost DESC;

-- 3.8 Most frequent procedures and their average cost
SELECT TOP 10 DESCRIPTION, COUNT(*) AS times_done, ROUND(AVG(BASE_COST), 2) AS avg_cost
FROM procedures
GROUP BY DESCRIPTION
ORDER BY times_done DESC;

-- 3.9 Latest blood pressure per patient, flagging 140/90 or higher (one reading, not a diagnosis)
WITH bp AS (
    SELECT PATIENT, [DATE],
           MAX(CASE WHEN CODE = '8480-6' THEN TRY_CAST(VALUE AS FLOAT) END) AS systolic,
           MAX(CASE WHEN CODE = '8462-4' THEN TRY_CAST(VALUE AS FLOAT) END) AS diastolic
    FROM observations
    WHERE CODE IN ('8480-6', '8462-4')
    GROUP BY PATIENT, [DATE]
), ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY PATIENT ORDER BY [DATE] DESC) AS rn FROM bp
)
SELECT p.[FIRST], p.[LAST], r.[DATE], r.systolic, r.diastolic,
       CASE WHEN r.systolic >= 140 OR r.diastolic >= 90 THEN 'High' ELSE 'Below 140/90' END AS bp_flag
FROM ranked r
JOIN patients p ON p.Id = r.PATIENT
WHERE r.rn = 1 AND p.DEATHDATE IS NULL
ORDER BY r.systolic DESC;

-- 3.10 Claim money flow by transaction type
SELECT [TYPE], COUNT(*) AS transactions,
       SUM(AMOUNT) AS total_amount, SUM(PAYMENTS) AS total_payments
FROM claims_transactions
GROUP BY [TYPE];

-- 3.11 Payer coverage rate on encounters
SELECT py.NAME AS payer, COUNT(*) AS visits, SUM(e.TOTAL_CLAIM_COST) AS billed,
       SUM(e.PAYER_COVERAGE) AS covered,
       ROUND(100.0 * SUM(e.PAYER_COVERAGE) / NULLIF(SUM(e.TOTAL_CLAIM_COST), 0), 1) AS covered_pct
FROM encounters e
JOIN payers py ON py.Id = e.PAYER
GROUP BY py.NAME
ORDER BY billed DESC;

-- 3.12 Busiest organizations and number of providers who saw patients there
SELECT TOP 10 o.NAME, o.CITY, COUNT(*) AS visits, COUNT(DISTINCT e.PROVIDER) AS providers_seen
FROM encounters e
JOIN organizations o ON o.Id = e.ORGANIZATION
GROUP BY o.Id, o.NAME, o.CITY
ORDER BY visits DESC;

-- 3.13 Immunization coverage: share of living patients with a flu shot in the last year
WITH flu AS (
    SELECT DISTINCT PATIENT FROM immunizations
    WHERE DESCRIPTION LIKE '%Influenza%' AND [DATE] >= DATEADD(YEAR, -1, GETDATE())
)
SELECT COUNT(*) AS living_patients, COUNT(f.PATIENT) AS vaccinated,
       ROUND(100.0 * COUNT(f.PATIENT) / NULLIF(COUNT(*), 0), 1) AS vaccinated_pct
FROM patients p
LEFT JOIN flu f ON f.PATIENT = p.Id
WHERE p.DEATHDATE IS NULL;

-- 3.14 Most common allergies
SELECT DESCRIPTION, CATEGORY, COUNT(DISTINCT PATIENT) AS patients
FROM allergies
GROUP BY DESCRIPTION, CATEGORY
ORDER BY patients DESC;

-- 3.15 Imaging volume by modality
SELECT MODALITY_DESCRIPTION, COUNT(DISTINCT Id) AS studies, COUNT(DISTINCT PATIENT) AS patients
FROM imaging_studies
GROUP BY MODALITY_DESCRIPTION
ORDER BY studies DESC;
