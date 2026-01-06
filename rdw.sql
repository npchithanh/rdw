-- Extract acute pancreatitis with sepsis patients
-- WITH ap_patients AS (
--   SELECT DISTINCT subject_id, hadm_id, stay_id
--   FROM `physionet-data.mimiciv_3_1_icu.icustays` icu
--   INNER JOIN `physionet-data.mimiciv_3_1_hosp.diagnoses_icd` diag
--     USING(subject_id, hadm_id)
--   WHERE (diag.icd_code LIKE '5770' OR diag.icd_code LIKE 'K85%')
--     AND icu.los > 1  -- ICU stay > 24 hours
-- ),
WITH ap_cohort AS (
  --7.481
  SELECT DISTINCT subject_id, hadm_id
  FROM `physionet-data.mimiciv_3_1_hosp.diagnoses_icd`
  WHERE icd_code = '5770' OR icd_code LIKE 'K85%'
), icu_stay AS (
  --94.458
  SELECT i.subject_id, i.hadm_id, stay_id, intime, los, race, gender, a.admittime, p.dod, 
    EXTRACT(YEAR FROM a.admittime) - p.anchor_year + p.anchor_age AS age,
    DATETIME_DIFF(a.dischtime, a.admittime, DAY) AS hosp_los,
    DATETIME_DIFF(i.outtime, i.intime, DAY) AS icu_los,
    CASE WHEN a.deathtime IS NOT NULL AND a.deathtime BETWEEN i.intime AND i.outtime THEN 1 ELSE 0 END AS mortality_icu,
    -- Tử vong trong viện: nếu deathtime nằm trong khoảng admission
    CASE WHEN a.deathtime IS NOT NULL AND a.deathtime BETWEEN a.admittime AND a.dischtime THEN 1 ELSE 0 END AS mortality_hosp,
    ROW_NUMBER() OVER (PARTITION BY i.subject_id ORDER BY intime) AS rn
  FROM `physionet-data.mimiciv_3_1_icu.icustays` AS i 
  JOIN `physionet-data.mimiciv_3_1_hosp.patients` p USING (subject_id) 
  JOIN `physionet-data.mimiciv_3_1_hosp.admissions` a USING (hadm_id) 
  JOIN ap_cohort USING (hadm_id)
  WHERE los >= 1
), ap_first_icu AS(
  --1100
  SELECT * FROM icu_stay WHERE rn = 1 --AND los >= 1
)--SELECT * FROM ap_first_icu;
, sepsis_patients AS (
  SELECT subject_id, stay_id, sofa
  FROM `physionet-data.mimiciv_3_1_derived.first_day_sofa`
  WHERE sofa >= 2
),
lab_rdw AS(
  SELECT
        ie.subject_id
        , ie.stay_id
        , MIN(rdw) AS rdw_min
        , MAX(rdw) AS rdw_max
    FROM `physionet-data.mimiciv_3_1_icu.icustays` ie
    LEFT JOIN `physionet-data.mimiciv_3_1_derived.complete_blood_count` le
        ON le.subject_id = ie.subject_id
            AND le.charttime >= DATETIME_SUB(ie.intime, INTERVAL '6' HOUR)
            AND le.charttime <= DATETIME_ADD(ie.intime, INTERVAL '1' DAY)
    GROUP BY ie.subject_id, ie.stay_id
)
, lab_data AS (
  SELECT 
    le.subject_id,
    le.stay_id,
    hemoglobin_max, glucose_max
  FROM `physionet-data.mimiciv_3_1_derived.first_day_lab` le
)
SELECT 
  ap.subject_id,
  ap.hadm_id,
  ap.stay_id,
  gender,
  race,
  age,
  los,
  mortality_icu,
  CASE WHEN dod <= DATETIME_ADD(admittime, INTERVAL 30 DAY) THEN 1 ELSE 0 END AS mortality_30d,
  lab.hemoglobin_max,
  lab.glucose_max,
  sep.sofa,
  rdw_max
FROM ap_first_icu ap
JOIN sepsis_patients sep USING(subject_id, stay_id)
JOIN lab_data lab USING(subject_id, stay_id)
JOIN lab_rdw USING(subject_id, stay_id)
WHERE lab.hemoglobin_max IS NOT NULL 
  AND lab.glucose_max IS NOT NULL
  AND rdw_max IS NOT NULL;