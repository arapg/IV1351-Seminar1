CREATE TABLE settings (
    max_teaching_load INT NOT NULL
);

CREATE TABLE job_title (
    job_title VARCHAR(100) NOT NULL PRIMARY KEY
);

CREATE TABLE skill_set (
    employee_skill VARCHAR(100) NOT NULL PRIMARY KEY
);

CREATE TABLE address (
    address_id VARCHAR(100) NOT NULL PRIMARY KEY,
    street VARCHAR(100) NOT NULL,
    zip CHAR(5) NOT NULL,
    city VARCHAR(100) NOT NULL,
    house_number INT NOT NULL
);

CREATE TABLE person (
    personal_number CHAR(12) NOT NULL PRIMARY KEY,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    address_id VARCHAR(100),
    FOREIGN KEY (address_id) REFERENCES address(address_id)
);

CREATE TABLE phone_number (
    personal_number CHAR(12) NOT NULL,
    phone_number VARCHAR(100) NOT NULL,
    PRIMARY KEY (personal_number, phone_number),
    FOREIGN KEY (personal_number) REFERENCES person(personal_number)
);

CREATE TABLE employee (
    employee_id VARCHAR(100) NOT NULL PRIMARY KEY,
    supervisor VARCHAR(100),
    personal_number CHAR(12) NOT NULL,
    job_title VARCHAR(100) NOT NULL,
    FOREIGN KEY (personal_number) REFERENCES person(personal_number),
    FOREIGN KEY (job_title) REFERENCES job_title(job_title),
    FOREIGN KEY (supervisor) REFERENCES employee(employee_id)
);

CREATE TABLE department (
    department_name VARCHAR(100) NOT NULL PRIMARY KEY,
    manager_id VARCHAR(100),
    FOREIGN KEY (manager_id) REFERENCES employee(employee_id)
);

CREATE TABLE employee_department (
    employee_id VARCHAR(100) NOT NULL,
    department_name VARCHAR(100) NOT NULL,
    PRIMARY KEY (employee_id, department_name),
    FOREIGN KEY (employee_id) REFERENCES employee(employee_id),
    FOREIGN KEY (department_name) REFERENCES department(department_name)
);

CREATE TABLE employee_skill_set (
    employee_skill VARCHAR(100) NOT NULL,
    employee_id VARCHAR(100) NOT NULL,
    PRIMARY KEY (employee_skill, employee_id),
    FOREIGN KEY (employee_skill) REFERENCES skill_set(employee_skill),
    FOREIGN KEY (employee_id) REFERENCES employee(employee_id)
);

-- Versioned salary, changed: unique ID as PK + one row per (employee, valid_from)
CREATE TABLE employee_salary_history (
    salary_history_id SERIAL PRIMARY KEY,
    employee_id VARCHAR(100) NOT NULL,
    salary DECIMAL(10, 2) NOT NULL,
    valid_from DATE NOT NULL,
    valid_to DATE,
    UNIQUE (employee_id, valid_from),
    FOREIGN KEY (employee_id) REFERENCES employee(employee_id),
    CHECK (valid_to IS NULL OR valid_to > valid_from)
);

CREATE TABLE course_layout (
    course_code CHAR(6) NOT NULL,
    layout_version INT NOT NULL,
    course_name VARCHAR(100) NOT NULL,
    min_student INT NOT NULL,
    max_student INT NOT NULL,
    hp DECIMAL(4, 1) NOT NULL,
    valid_from DATE NOT NULL,
    valid_to DATE,
    is_current BOOLEAN,
    PRIMARY KEY (course_code, layout_version)
);

CREATE TABLE course_instance (
    instance_id VARCHAR(100) NOT NULL PRIMARY KEY,
    course_code CHAR(6) NOT NULL,
    layout_version INT NOT NULL,
    num_students INT NOT NULL,
    study_period INT NOT NULL,
    study_year DATE NOT NULL,
    FOREIGN KEY (course_code, layout_version) REFERENCES course_layout(course_code, layout_version)
);

-- One row per activity type in a course layout (changed)
CREATE TABLE teaching_activity (
    activity_id VARCHAR(20) NOT NULL PRIMARY KEY,
    course_code CHAR(6) NOT NULL,
    layout_version INT NOT NULL,
    activity_type VARCHAR(100) NOT NULL,
    factor DECIMAL(4, 1),
    FOREIGN KEY (course_code, layout_version) REFERENCES course_layout(course_code, layout_version),
    UNIQUE (course_code, layout_version, activity_type)
);

CREATE TABLE planned_activity (
    instance_id VARCHAR(100) NOT NULL,
    activity_id VARCHAR(20) NOT NULL,
    planned_hours INT NOT NULL,
    PRIMARY KEY (instance_id, activity_id),
    FOREIGN KEY (instance_id) REFERENCES course_instance(instance_id),
    FOREIGN KEY (activity_id) REFERENCES teaching_activity(activity_id)
);

CREATE TABLE allocation (
    instance_id VARCHAR(100) NOT NULL,
    activity_id VARCHAR(20) NOT NULL,
    employee_id VARCHAR(100) NOT NULL,
    allocated_hours DECIMAL(5, 2),
    PRIMARY KEY (instance_id, activity_id, employee_id),
    FOREIGN KEY (instance_id) REFERENCES course_instance(instance_id),
    FOREIGN KEY (activity_id) REFERENCES teaching_activity(activity_id),
    FOREIGN KEY (employee_id) REFERENCES employee(employee_id)
);

-- Make sure maximum teaching load is enforced (changed, higher grade task)
CREATE OR REPLACE FUNCTION enforce_max_teaching_load()
RETURNS TRIGGER AS $$
DECLARE
    max_load INT;
    study_yr DATE;
    study_per INT;
    cnt INT;
BEGIN
    SELECT s.max_teaching_load INTO max_load FROM settings s LIMIT 1;

    SELECT ci.study_year, ci.study_period INTO study_yr, study_per
    FROM course_instance ci
    WHERE ci.instance_id = NEW.instance_id;

    IF TG_OP = 'INSERT' THEN
        SELECT COUNT(DISTINCT a.instance_id) INTO cnt
        FROM allocation a
        JOIN course_instance ci2 ON ci2.instance_id = a.instance_id
        WHERE a.employee_id = NEW.employee_id
          AND ci2.study_year = study_yr
          AND ci2.study_period = study_per;

        IF NOT EXISTS (
            SELECT 1 FROM allocation a
            WHERE a.employee_id = NEW.employee_id
              AND a.instance_id = NEW.instance_id
        ) AND cnt >= max_load THEN
            RAISE EXCEPTION 'employee % exceeds max_teaching_load (%) for study_year % study_period %',
                NEW.employee_id, max_load, study_yr, study_per;
        END IF;

    ELSIF TG_OP = 'UPDATE'
          AND (OLD.employee_id IS DISTINCT FROM NEW.employee_id
               OR OLD.instance_id IS DISTINCT FROM NEW.instance_id) THEN
        SELECT COUNT(DISTINCT a.instance_id) INTO cnt
        FROM allocation a
        JOIN course_instance ci2 ON ci2.instance_id = a.instance_id
        WHERE a.employee_id = NEW.employee_id
          AND ci2.study_year = study_yr
          AND ci2.study_period = study_per
          AND a.ctid IS DISTINCT FROM OLD.ctid;

        IF NOT EXISTS (
            SELECT 1 FROM allocation a
            WHERE a.employee_id = NEW.employee_id
              AND a.instance_id = NEW.instance_id
              AND a.ctid IS DISTINCT FROM OLD.ctid
        ) AND cnt >= max_load THEN
            RAISE EXCEPTION 'employee % exceeds max_teaching_load (%) for study_year % study_period %',
                NEW.employee_id, max_load, study_yr, study_per;
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_allocation_max_load
    BEFORE INSERT OR UPDATE OF (employee_id, instance_id)
    ON allocation
    FOR EACH ROW
    EXECUTE FUNCTION enforce_max_teaching_load();
