CREATE TABLE `jobs` (
  `id` BIGINT AUTO_INCREMENT PRIMARY KEY,
  `salary` DECIMAL(12, 2) NOT NULL,
  `company_id` BIGINT,
  FOREIGN KEY (`company_id`) REFERENCES companies(id),
  INDEX idx_company (company_id)
) ENGINE=InnoDB;
ALTER TABLE jobs MODIFY COLUMN salary DECIMAL(14, 2) NULL;
ALTER TABLE jobs CHANGE company_id employer_id BIGINT NOT NULL;
