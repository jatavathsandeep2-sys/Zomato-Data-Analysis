-- ZOMATO RESTAURANT ANALYSIS - MySQL PROJECT

-- =====================================================================================================
-- PART 1  CREATE THE DATABASE AND LOAD THE DATA
-- =====================================================================================================
SET SQL_SAFE_UPDATES = 0;
SET SESSION cte_max_recursion_depth = 5000;

DROP DATABASE IF EXISTS zomato_analysis;
CREATE DATABASE zomato_analysis;
USE zomato_analysis;

CREATE TABLE zomato (
    RestaurantID       INT,
    RestaurantName     VARCHAR(255),
    CountryCode        INT,
    City               VARCHAR(100),
    Address            VARCHAR(500),
    Locality           VARCHAR(255),
    LocalityVerbose    VARCHAR(500),
    Longitude          DECIMAL(10,6),
    Latitude           DECIMAL(10,6),
    Cuisines           VARCHAR(500),
    Currency           VARCHAR(100),
    HasTableBooking    VARCHAR(10),
    HasOnlineDelivery  VARCHAR(10),
    IsDeliveringNow    VARCHAR(10),
    SwitchToOrderMenu  VARCHAR(10),
    PriceRange         INT,
    Votes              INT,
    AverageCostForTwo  INT,
    AggregateRating    DECIMAL(3,2),
    DatekeyOpening     VARCHAR(30)
);

LOAD DATA INFILE
'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/Zomato Restaurant Data sql.csv'
INTO TABLE zomato
FIELDS TERMINATED BY ','
ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 ROWS;

-- Country lookup table
CREATE TABLE country (
    CountryCode  INT PRIMARY KEY,
    Country      VARCHAR(50)
);
INSERT INTO country (CountryCode, Country) VALUES
(1, 'India'), (14, 'Australia'), (30, 'Brazil'), (37, 'Canada'), (94, 'Indonesia'),
(148, 'New Zealand'), (162, 'Phillipines'), (166, 'Qatar'), (184, 'Singapore'), (189, 'South Africa'),
(191, 'Sri Lanka'), (208, 'Turkey'), (214, 'UAE'), (215, 'United Kingdom'), (216, 'United States');

SELECT (SELECT COUNT(*) FROM zomato)  AS restaurants_loaded,
       (SELECT COUNT(*) FROM country) AS countries_loaded;

-- =====================================================================================================
-- PART 2  DATA CHECKS
-- =====================================================================================================

-- 2.1 Duplicates and unique IDs
SELECT COUNT(*) AS total_rows, COUNT(RestaurantID) AS non_null_ids, COUNT(DISTINCT RestaurantID) AS unique_ids,
       COUNT(*) - COUNT(DISTINCT RestaurantID) AS duplicate_ids
FROM zomato;

-- 2.2 Missing / blank values in every column
SELECT SUM(RestaurantName IS NULL OR RestaurantName = '')       AS blank_name,
       SUM(City IS NULL OR City = '')                           AS blank_city,
       SUM(Address IS NULL OR Address = '')                     AS blank_address,
       SUM(Locality IS NULL OR Locality = '')                   AS blank_locality,
       SUM(LocalityVerbose IS NULL OR LocalityVerbose = '')     AS blank_locality_verbose,
       SUM(Cuisines IS NULL OR Cuisines = '')                   AS blank_cuisines,
       SUM(Currency IS NULL OR Currency = '')                   AS blank_currency,
       SUM(HasTableBooking = '' OR HasOnlineDelivery = '' OR IsDeliveringNow = '' OR SwitchToOrderMenu = '') AS blank_yes_no,
       SUM(DatekeyOpening IS NULL OR DatekeyOpening = '')       AS blank_date
FROM zomato;

-- 2.3 Distinct values in the Yes/No columns
SELECT DISTINCT HasTableBooking, HasOnlineDelivery, IsDeliveringNow, SwitchToOrderMenu FROM zomato;

-- 2.4 Rating, price range and votes checks
SELECT MIN(AggregateRating) AS min_rating, MAX(AggregateRating) AS max_rating,
       SUM(AggregateRating = 1.0) AS rating_1_0_placeholders,
       MIN(CASE WHEN AggregateRating > 1.0 THEN AggregateRating END) AS lowest_real_rating,
       SUM(AggregateRating = 1.0 AND Votes = 0) AS placeholders_with_0_votes,
       COUNT(DISTINCT PriceRange) AS price_ranges, MIN(Votes) AS min_votes, MAX(Votes) AS max_votes
FROM zomato;

-- 2.5 Cost for two by country and currency
SELECT c.Country, z.Currency, COUNT(*) AS restaurants, MIN(z.AverageCostForTwo) AS min_cost, MAX(z.AverageCostForTwo) AS max_cost,
       SUM(z.AverageCostForTwo = 0) AS zero_cost
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode
GROUP BY c.Country, z.Currency
ORDER BY max_cost DESC;

-- 2.6 Latitude / longitude range and missing (0,0) coordinates
SELECT MIN(Latitude) AS min_latitude, MAX(Latitude) AS max_latitude, MIN(Longitude) AS min_longitude, MAX(Longitude) AS max_longitude,
       SUM(Latitude = 0 AND Longitude = 0) AS missing_coordinates
FROM zomato;

-- 2.7 Date conversion and country code checks
SELECT COUNT(*) AS total_records,
       SUM(STR_TO_DATE(DatekeyOpening, '%Y_%c_%e') IS NULL) AS invalid_dates,
       SUM(CountryCode NOT IN (SELECT CountryCode FROM country)) AS unmatched_country_codes
FROM zomato;

-- =====================================================================================================
-- PART 3  DATA CLEANING AND PREPARATION
-- =====================================================================================================

-- 3.1 Set RestaurantID as the primary key
ALTER TABLE zomato ADD PRIMARY KEY (RestaurantID);

-- 3.2 Replace blank cuisines with 'Not Specified'
UPDATE zomato SET Cuisines = 'Not Specified' WHERE Cuisines = '' OR Cuisines IS NULL;

-- 3.3 Convert the opening date text to DATE
UPDATE zomato SET DatekeyOpening = DATE_FORMAT(STR_TO_DATE(DatekeyOpening, '%Y_%c_%e'), '%Y-%m-%d');
ALTER TABLE zomato MODIFY COLUMN DatekeyOpening DATE;

-- 3.4 Fix the country name typo and the corrupted city names
UPDATE country SET Country = 'Philippines' WHERE CountryCode = 162;
UPDATE zomato SET City = 'São Paulo' WHERE City = 'Sí£o Paulo';
UPDATE zomato SET City = 'Brasília'  WHERE City = 'Brasí_lia';
UPDATE zomato SET City = 'İstanbul'  WHERE City = 'ÛÁstanbul';

-- 3.5 New helper columns
ALTER TABLE zomato
    ADD COLUMN RatingValid            DECIMAL(3,2),
    ADD COLUMN LocalityCity           VARCHAR(400),
    ADD COLUMN AverageCostForTwo_INR  DOUBLE,
    ADD COLUMN Segment                VARCHAR(40);

UPDATE zomato SET RatingValid  = NULLIF(AggregateRating, 1.0),
                  LocalityCity = CONCAT(Locality, ', ', City);

-- 3.6 Currency table and cost for two in INR (ECB reference rates, 01-Jul-2026)
CREATE TABLE currency (
    CountryCode   INT PRIMARY KEY,
    ISO_Code      CHAR(3),
    Currency_Name VARCHAR(40),
    INR_per_Unit  DOUBLE,
    Source        VARCHAR(120)
);
SET @inr_per_eur = 108.4215, @usd_per_eur = 1.1383;
SET @inr_per_usd = @inr_per_eur / @usd_per_eur;
INSERT INTO currency VALUES
(1,   'INR', 'Indian rupee',       1,                                   'Base currency'),
(14,  'AUD', 'Australian dollar',  @inr_per_eur / 1.6518,               'ECB 01-Jul-2026'),
(30,  'BRL', 'Brazilian real',     @inr_per_eur / 5.9048,               'ECB 01-Jul-2026'),
(37,  'CAD', 'Canadian dollar',    @inr_per_eur / 1.6191,               'ECB 01-Jul-2026'),
(94,  'IDR', 'Indonesian rupiah',  @inr_per_eur / 20444.89,             'ECB 01-Jul-2026'),
(148, 'NZD', 'New Zealand dollar', @inr_per_eur / 2.0069,               'ECB 01-Jul-2026'),
(162, NULL,  'Not verified',       NULL,                                'Label says Botswana Pula for the Philippines - not converted'),
(166, 'QAR', 'Qatari riyal',       @inr_per_usd / 3.64,                 'USD peg 3.64 + ECB 01-Jul-2026'),
(184, 'SGD', 'Singapore dollar',   @inr_per_eur / 1.4762,               'ECB 01-Jul-2026'),
(189, 'ZAR', 'South African rand', @inr_per_eur / 18.7064,              'ECB 01-Jul-2026'),
(191, 'LKR', 'Sri Lankan rupee',   @inr_per_usd / ((331.5503 + 341.0913) / 2), 'CBSL mid-rate + ECB 01-Jul-2026'),
(208, 'TRY', 'Turkish lira',       @inr_per_eur / 53.1266,              'ECB 01-Jul-2026'),
(214, 'AED', 'UAE dirham',         @inr_per_usd / 3.6725,               'USD peg 3.6725 + ECB 01-Jul-2026'),
(215, 'GBP', 'Pound sterling',     @inr_per_eur / 0.85973,              'ECB 01-Jul-2026'),
(216, 'USD', 'US dollar',          @inr_per_eur / 1.1383,               'ECB 01-Jul-2026');

UPDATE zomato z JOIN currency cu ON cu.CountryCode = z.CountryCode
SET z.AverageCostForTwo_INR = CASE WHEN z.AverageCostForTwo > 0 THEN z.AverageCostForTwo * cu.INR_per_Unit END;

SELECT c.Country, cu.ISO_Code, ROUND(cu.INR_per_Unit, 4) AS inr_per_unit, cu.Source,
       COUNT(*) AS restaurants, SUM(z.AverageCostForTwo_INR IS NULL) AS without_inr_cost
FROM currency cu JOIN country c ON c.CountryCode = cu.CountryCode JOIN zomato z ON z.CountryCode = cu.CountryCode
GROUP BY c.Country, cu.ISO_Code, cu.INR_per_Unit, cu.Source
ORDER BY restaurants DESC;

-- 3.7 Calendar table (2010-2018): Year, Quarter, Month, Financial Month / Quarter / Year (April-March)
CREATE TABLE calendar (
    CalDate          DATE PRIMARY KEY,
    CalYear          SMALLINT,
    CalQuarter       CHAR(2),
    MonthNumber      TINYINT,
    MonthName        VARCHAR(10),
    FinancialMonth   VARCHAR(4),
    FinancialQuarter CHAR(3),
    FinancialYear    CHAR(9)
);
INSERT INTO calendar
WITH RECURSIVE d AS (SELECT DATE('2010-01-01') AS dt UNION ALL SELECT dt + INTERVAL 1 DAY FROM d WHERE dt < '2018-12-31')
SELECT dt, YEAR(dt), CONCAT('Q', QUARTER(dt)), MONTH(dt), MONTHNAME(dt),
       CONCAT('FM', MOD(MONTH(dt) + 8, 12) + 1),
       CONCAT('FQ', FLOOR(MOD(MONTH(dt) + 8, 12) / 3) + 1),
       CONCAT('FY', IF(MONTH(dt) >= 4, YEAR(dt), YEAR(dt) - 1), '-', LPAD(MOD(IF(MONTH(dt) >= 4, YEAR(dt), YEAR(dt) - 1) + 1, 100), 2, '0'))
FROM d;

-- 3.8 Cuisine table (one row per restaurant per cuisine)
CREATE TABLE zomato_cuisine (
    RestaurantID INT,
    Cuisine      VARCHAR(100),
    PRIMARY KEY (RestaurantID, Cuisine)
);
INSERT INTO zomato_cuisine
WITH RECURSIVE n AS (SELECT 1 AS k UNION ALL SELECT k + 1 FROM n WHERE k < 10)
SELECT DISTINCT z.RestaurantID, TRIM(SUBSTRING_INDEX(SUBSTRING_INDEX(z.Cuisines, ',', n.k), ',', -1))
FROM zomato z
JOIN n ON n.k <= 1 + LENGTH(z.Cuisines) - LENGTH(REPLACE(z.Cuisines, ',', ''));

-- 3.9 Segment thresholds and restaurant segments
CREATE TABLE segment_thresholds AS
WITH r AS (SELECT RatingValid AS x, ROW_NUMBER() OVER (ORDER BY RatingValid) AS rn, COUNT(*) OVER () AS n FROM zomato WHERE RatingValid IS NOT NULL),
     v AS (SELECT Votes AS x,       ROW_NUMBER() OVER (ORDER BY Votes)       AS rn, COUNT(*) OVER () AS n FROM zomato WHERE RatingValid IS NOT NULL),
     p AS (SELECT 'rating' AS src, 0.25 AS pct UNION ALL SELECT 'rating', 0.50 UNION ALL SELECT 'rating', 0.75
           UNION ALL SELECT 'votes', 0.50 UNION ALL SELECT 'votes', 0.75),
     pos AS (SELECT p.src, p.pct, 1 + ((SELECT MAX(n) FROM r) - 1) * p.pct AS h FROM p),
     val AS (SELECT pos.src, pos.pct,
                    MAX(CASE WHEN s.rn = FLOOR(pos.h) THEN s.x END)
                  + (pos.h - FLOOR(pos.h)) * (COALESCE(MAX(CASE WHEN s.rn = FLOOR(pos.h) + 1 THEN s.x END), MAX(CASE WHEN s.rn = FLOOR(pos.h) THEN s.x END))
                                              - MAX(CASE WHEN s.rn = FLOOR(pos.h) THEN s.x END)) AS v
             FROM pos JOIN (SELECT 'rating' AS src, x, rn FROM r UNION ALL SELECT 'votes', x, rn FROM v) s
               ON s.src = pos.src AND s.rn IN (FLOOR(pos.h), FLOOR(pos.h) + 1)
             GROUP BY pos.src, pos.pct, pos.h)
SELECT ROUND(MAX(CASE WHEN src = 'rating' AND pct = 0.25 THEN v END), 2) AS rating_p25,
       ROUND(MAX(CASE WHEN src = 'rating' AND pct = 0.50 THEN v END), 2) AS rating_median,
       ROUND(MAX(CASE WHEN src = 'rating' AND pct = 0.75 THEN v END), 2) AS rating_p75,
       ROUND(MAX(CASE WHEN src = 'votes'  AND pct = 0.50 THEN v END), 1) AS votes_median,
       ROUND(MAX(CASE WHEN src = 'votes'  AND pct = 0.75 THEN v END), 1) AS votes_p75
FROM val;

UPDATE zomato z CROSS JOIN segment_thresholds t
SET z.Segment = CASE WHEN z.RatingValid IS NULL                                         THEN 'Not Rated'
                     WHEN z.RatingValid >= t.rating_p75 AND z.Votes >= t.votes_median  THEN 'High Performing'
                     WHEN z.RatingValid <= t.rating_p25                                THEN 'At Risk'
                     WHEN z.RatingValid >= t.rating_median AND z.Votes < t.votes_median THEN 'Hidden Potential'
                     ELSE 'Core (Mid-tier)' END;

SELECT * FROM segment_thresholds;

-- =====================================================================================================
-- PART 4  BUSINESS QUESTIONS
-- =====================================================================================================

-- ---------------- OBJECTIVE 1: MARKET LANDSCAPE ----------------

-- Q1) How large is the Zomato restaurant dataset in terms of its global coverage?
SELECT COUNT(*)                     AS Total_Restaurants,
       COUNT(DISTINCT c.Country)    AS Total_Countries,
       COUNT(DISTINCT z.City)       AS Total_Cities,
       COUNT(DISTINCT z.LocalityCity) AS Total_Localities,
       COUNT(DISTINCT z.Locality)   AS Distinct_Locality_Names,
       (SELECT COUNT(DISTINCT Cuisine) FROM zomato_cuisine WHERE Cuisine <> 'Not Specified') AS Total_Cuisines
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode;

-- Q2) Average rating and total votes
SELECT ROUND(AVG(RatingValid), 2)     AS Avg_Rating,
       COUNT(RatingValid)             AS Rated_Restaurants,
       SUM(RatingValid IS NULL)       AS Not_Rated_Restaurants,
       ROUND(AVG(AggregateRating), 2) AS Avg_Rating_If_1_0_Kept,
       SUM(Votes)                     AS Total_Votes
FROM zomato;

-- Q3) % of restaurants offering online delivery, table booking, delivering now; high / low ratings
SELECT CONCAT(ROUND(AVG(HasTableBooking = 'Yes') * 100, 1), '%')   AS TableBooking_Percentage,
       CONCAT(ROUND(AVG(HasOnlineDelivery = 'Yes') * 100, 1), '%') AS OnlineDelivery_Percentage,
       CONCAT(ROUND(AVG(IsDeliveringNow = 'Yes') * 100, 1), '%')   AS CurrentlyDelivering_Percentage,
       CONCAT(ROUND(AVG(RatingValid >= 4.0) * 100, 1), '%')        AS High_Rating_Percentage,
       CONCAT(ROUND(AVG(RatingValid < 2.5) * 100, 1), '%')         AS Low_Rating_Percentage,
       CONCAT(ROUND(AVG(RatingValid IS NULL) * 100, 1), '%')       AS Not_Rated_Percentage
FROM zomato;

-- Q4) Number of restaurants by country (largest markets)
SELECT c.Country, COUNT(*) AS Total_Restaurants,
       CONCAT(ROUND(COUNT(*) * 100 / SUM(COUNT(*)) OVER (), 1), '%') AS Share
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode
GROUP BY c.Country
ORDER BY Total_Restaurants DESC;

-- Q5) Which price ranges are covered? Restaurants and average cost for two (INR) by price range
SELECT PriceRange, COUNT(*) AS Total_Restaurants,
       CONCAT(ROUND(COUNT(*) * 100 / SUM(COUNT(*)) OVER (), 0), '%') AS Share,
       ROUND(AVG(AverageCostForTwo_INR), 0) AS Avg_Cost_For_Two_INR
FROM zomato
GROUP BY PriceRange
ORDER BY PriceRange;

-- Q6) Top 10 cities by restaurant count, with average rating
SELECT City, COUNT(*) AS Total_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating
FROM zomato
GROUP BY City
ORDER BY Total_Restaurants DESC, City
LIMIT 10;

-- Q7) Top 10 localities by restaurant count (locality + city)
SELECT LocalityCity AS Locality, COUNT(*) AS Total_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating
FROM zomato
GROUP BY LocalityCity
ORDER BY Total_Restaurants DESC, LocalityCity
LIMIT 10;

-- Q8) Highest and lowest real rating in each country (1.0 placeholders excluded)
SELECT c.Country, COUNT(z.RatingValid) AS Rated_Restaurants,
       MAX(z.RatingValid) AS Highest_Rating, MIN(z.RatingValid) AS Lowest_Rating
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode
GROUP BY c.Country
ORDER BY Rated_Restaurants DESC;

-- Q9) Average rating by country
SELECT c.Country, COUNT(*) AS Total_Restaurants, COUNT(z.RatingValid) AS Rated_Restaurants,
       ROUND(AVG(z.RatingValid), 2) AS Avg_Rating,
       CASE WHEN COUNT(z.RatingValid) < 30 THEN 'Small sample (< 30 rated)' ELSE '' END AS Note
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode
GROUP BY c.Country
ORDER BY Avg_Rating DESC;

-- ---------------- OBJECTIVE 2: CUISINES ----------------

-- Q10) Top 10 most common cuisines (number of restaurants serving each cuisine)
SELECT zc.Cuisine, COUNT(*) AS Total_Restaurants,
       CONCAT(ROUND(COUNT(*) * 100 / (SELECT COUNT(*) FROM zomato), 0), '%') AS Share_Of_Restaurants
FROM zomato_cuisine zc
WHERE zc.Cuisine <> 'Not Specified'
GROUP BY zc.Cuisine
ORDER BY Total_Restaurants DESC
LIMIT 10;

-- Q11) Highest and lowest rated cuisines (only cuisines with at least 30 rated restaurants)
WITH cuisine_rating AS (
    SELECT zc.Cuisine, COUNT(z.RatingValid) AS Rated_Restaurants, AVG(z.RatingValid) AS Avg_Rating
    FROM zomato_cuisine zc JOIN zomato z ON z.RestaurantID = zc.RestaurantID
    WHERE zc.Cuisine <> 'Not Specified'
    GROUP BY zc.Cuisine
    HAVING COUNT(z.RatingValid) >= 30)
(SELECT 'Highest' AS Rank_Group, Cuisine, Rated_Restaurants, ROUND(Avg_Rating, 2) AS Avg_Rating FROM cuisine_rating ORDER BY Avg_Rating DESC LIMIT 5)
UNION ALL
(SELECT 'Lowest', Cuisine, Rated_Restaurants, ROUND(Avg_Rating, 2) FROM cuisine_rating ORDER BY Avg_Rating ASC LIMIT 5);

-- Q12) Most popular cuisines: total votes received by restaurants serving each cuisine
SELECT zc.Cuisine, COUNT(*) AS Total_Restaurants, SUM(z.Votes) AS Total_Votes,
       ROUND(SUM(z.Votes) / COUNT(*), 0) AS Votes_Per_Restaurant
FROM zomato_cuisine zc JOIN zomato z ON z.RestaurantID = zc.RestaurantID
WHERE zc.Cuisine <> 'Not Specified'
GROUP BY zc.Cuisine
ORDER BY Total_Votes DESC
LIMIT 10;

-- ---------------- OBJECTIVE 3: PRICING ----------------

-- Q13) Average rating, votes and cost (INR) by price range
SELECT PriceRange, COUNT(*) AS Total_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating,
       ROUND(AVG(Votes), 0) AS Avg_Votes, ROUND(AVG(AverageCostForTwo_INR), 0) AS Avg_Cost_For_Two_INR
FROM zomato
GROUP BY PriceRange
ORDER BY PriceRange;

-- Q14) Average cost for two by country - local currency and converted to INR
SELECT c.Country, IFNULL(cu.ISO_Code, 'Unverified') AS Local_Currency, COUNT(*) AS Total_Restaurants,
       ROUND(AVG(NULLIF(z.AverageCostForTwo, 0)), 0) AS Avg_Cost_Local_Currency,
       ROUND(AVG(z.AverageCostForTwo_INR), 0)       AS Avg_Cost_INR
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode JOIN currency cu ON cu.CountryCode = z.CountryCode
GROUP BY c.Country, cu.ISO_Code
ORDER BY Avg_Cost_INR DESC;

-- Q15) How many restaurants fall in each cost-for-two bucket (INR), and how are they rated?
SELECT CASE WHEN AverageCostForTwo_INR <= 500  THEN '1) 0 - 500'
            WHEN AverageCostForTwo_INR <= 1000 THEN '2) 500 - 1,000'
            WHEN AverageCostForTwo_INR <= 2000 THEN '3) 1,000 - 2,000'
            WHEN AverageCostForTwo_INR <= 5000 THEN '4) 2,000 - 5,000'
            ELSE '5) Above 5,000' END AS Cost_Bucket_INR,
       COUNT(*) AS Total_Restaurants,
       ROUND(AVG(RatingValid), 2) AS Avg_Rating
FROM zomato
WHERE AverageCostForTwo_INR IS NOT NULL
GROUP BY Cost_Bucket_INR
ORDER BY Cost_Bucket_INR;

-- Q16) Correlation: does price range move with rating and with votes? (Pearson r, -1 to +1)
SELECT 'Price range vs rating' AS Pair,
       CAST((COUNT(*) * SUM(PriceRange * RatingValid) - SUM(PriceRange) * SUM(RatingValid))
           / SQRT((COUNT(*) * SUM(PriceRange * PriceRange) - POW(SUM(PriceRange), 2))
                * (COUNT(*) * SUM(RatingValid * RatingValid) - POW(SUM(RatingValid), 2))) AS DECIMAL(4,2)) AS Correlation_r
FROM zomato WHERE RatingValid IS NOT NULL
UNION ALL
SELECT 'Price range vs votes',
       CAST((COUNT(*) * SUM(PriceRange * Votes) - SUM(PriceRange) * SUM(Votes))
           / SQRT((COUNT(*) * SUM(PriceRange * PriceRange) - POW(SUM(PriceRange), 2))
                * (COUNT(*) * SUM(CAST(Votes AS DECIMAL(20,0)) * Votes) - POW(SUM(Votes), 2))) AS DECIMAL(4,2))
FROM zomato;

-- Q17) Are expensive restaurants always better? Rating mix inside each price range (rated restaurants)
SELECT PriceRange, COUNT(*) AS Rated_Restaurants,
       CONCAT(ROUND(AVG(RatingValid < 3.0) * 100, 1), '%')                       AS Below_3_0,
       CONCAT(ROUND(AVG(RatingValid >= 3.0 AND RatingValid < 3.5) * 100, 1), '%') AS From_3_0_to_3_4,
       CONCAT(ROUND(AVG(RatingValid >= 3.5 AND RatingValid < 4.0) * 100, 1), '%') AS From_3_5_to_3_9,
       CONCAT(ROUND(AVG(RatingValid >= 4.0) * 100, 1), '%')                       AS From_4_0_up
FROM zomato
WHERE RatingValid IS NOT NULL
GROUP BY PriceRange
ORDER BY PriceRange;

-- ---------------- OBJECTIVE 4: SERVICE FEATURES ----------------

-- Q18) Does online delivery affect ratings and votes?
SELECT HasOnlineDelivery, COUNT(*) AS Rated_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating, ROUND(AVG(Votes), 0) AS Avg_Votes
FROM zomato
WHERE RatingValid IS NOT NULL AND CountryCode IN (1, 214)
GROUP BY HasOnlineDelivery
ORDER BY HasOnlineDelivery DESC;

-- Q19) Table booking vs ratings and votes (rated restaurants)
SELECT HasTableBooking, COUNT(*) AS Rated_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating, ROUND(AVG(Votes), 0) AS Avg_Votes
FROM zomato
WHERE RatingValid IS NOT NULL
GROUP BY HasTableBooking
ORDER BY HasTableBooking DESC;

-- Q20) Does price range explain the service differences? (a) who offers the services
SELECT PriceRange, COUNT(*) AS Total_Restaurants,
       CONCAT(ROUND(AVG(HasOnlineDelivery = 'Yes') * 100, 0), '%') AS Offering_Online_Delivery,
       CONCAT(ROUND(AVG(HasTableBooking = 'Yes') * 100, 0), '%')   AS Offering_Table_Booking
FROM zomato
GROUP BY PriceRange
ORDER BY PriceRange;

-- Q21) (b) same price range, with vs without table booking: does booking still rate higher?
SELECT PriceRange,
       SUM(HasTableBooking = 'Yes') AS Booking_Yes_Rated, ROUND(AVG(CASE WHEN HasTableBooking = 'Yes' THEN RatingValid END), 2) AS Booking_Yes_Avg,
       SUM(HasTableBooking = 'No')  AS Booking_No_Rated,  ROUND(AVG(CASE WHEN HasTableBooking = 'No'  THEN RatingValid END), 2) AS Booking_No_Avg
FROM zomato
WHERE RatingValid IS NOT NULL
GROUP BY PriceRange
ORDER BY PriceRange;

-- ---------------- OBJECTIVE 5: DELIVERY OPPORTUNITIES ----------------

-- Q22) Well-rated localities with low online delivery adoption
WITH market AS (SELECT * FROM zomato WHERE CountryCode IN (1, 214)),
     market_avg AS (SELECT AVG(RatingValid) AS avg_rating FROM market)
SELECT m.City, m.LocalityCity AS Locality, COUNT(*) AS Total_Restaurants, ROUND(AVG(m.RatingValid), 2) AS Avg_Rating,
       CONCAT(ROUND(AVG(m.HasOnlineDelivery = 'Yes') * 100, 1), '%') AS Online_Delivery_Percentage
FROM market m
GROUP BY m.City, m.LocalityCity
HAVING COUNT(*) >= 20 AND AVG(m.RatingValid) >= (SELECT avg_rating FROM market_avg)
ORDER BY AVG(m.HasOnlineDelivery = 'Yes'), Locality
LIMIT 10;

-- Q23) Well-rated cuisines with low online delivery adoption (same rule, at least 30 restaurants)
WITH market AS (SELECT * FROM zomato WHERE CountryCode IN (1, 214)),
     market_avg AS (SELECT AVG(RatingValid) AS avg_rating FROM market)
SELECT zc.Cuisine, COUNT(*) AS Total_Restaurants, ROUND(AVG(m.RatingValid), 2) AS Avg_Rating,
       CONCAT(ROUND(AVG(m.HasOnlineDelivery = 'Yes') * 100, 1), '%') AS Online_Delivery_Percentage
FROM zomato_cuisine zc JOIN market m ON m.RestaurantID = zc.RestaurantID
WHERE zc.Cuisine <> 'Not Specified'
GROUP BY zc.Cuisine
HAVING COUNT(*) >= 30 AND AVG(m.RatingValid) >= (SELECT avg_rating FROM market_avg)
ORDER BY AVG(m.HasOnlineDelivery = 'Yes'), zc.Cuisine
LIMIT 10;

-- ---------------- OBJECTIVE 6: RESTAURANT SEGMENTS ----------------

-- Q24) Restaurant segmentation (High Performing, Hidden Potential, At Risk, Core, Not Rated)
SELECT Segment, COUNT(*) AS Total_Restaurants,
       CONCAT(ROUND(COUNT(*) * 100 / SUM(COUNT(*)) OVER (), 1), '%') AS Share
FROM zomato
GROUP BY Segment
ORDER BY FIELD(Segment, 'High Performing', 'Hidden Potential', 'At Risk', 'Core (Mid-tier)', 'Not Rated');

-- Q25) Restaurant performance by segment
SELECT Segment, COUNT(*) AS Total_Restaurants, ROUND(AVG(RatingValid), 2) AS Avg_Rating, ROUND(AVG(Votes), 0) AS Avg_Votes,
       ROUND(AVG(AverageCostForTwo_INR), 0) AS Avg_Cost_For_Two_INR,
       CONCAT(ROUND(AVG(HasOnlineDelivery = 'Yes') * 100, 0), '%') AS Online_Delivery_Percentage
FROM zomato
GROUP BY Segment
ORDER BY FIELD(Segment, 'High Performing', 'Hidden Potential', 'At Risk', 'Core (Mid-tier)', 'Not Rated');

-- Q26) Locations with the most At Risk restaurants
SELECT c.Country, z.City, COUNT(*) AS Total_Risk_Restaurants
FROM zomato z JOIN country c ON c.CountryCode = z.CountryCode
WHERE z.Segment = 'At Risk'
GROUP BY c.Country, z.City
ORDER BY Total_Risk_Restaurants DESC
LIMIT 10;

-- Q27) Priority list: low rating (<= 3.0) but high engagement (votes >= 181, top 25%) - many unhappy customers
SELECT z.RestaurantName, z.LocalityCity AS Locality, z.RatingValid AS Rating, z.Votes
FROM zomato z CROSS JOIN segment_thresholds t
WHERE z.RatingValid <= t.rating_p25 AND z.Votes >= t.votes_p75
ORDER BY z.Votes DESC
LIMIT 10;

-- ---------------- OBJECTIVE 7: GROWTH OVER TIME ----------------

-- Q28) How many restaurants were opened in each year?
SELECT YEAR(DatekeyOpening) AS Opening_Year, COUNT(*) AS Total_Restaurants
FROM zomato
GROUP BY Opening_Year
ORDER BY Opening_Year;

-- Q29) Year-over-Year (YoY) restaurant growth
WITH Yearly_Opening AS (
    SELECT YEAR(DatekeyOpening) AS Opening_Year, COUNT(*) AS Total_Restaurants FROM zomato GROUP BY YEAR(DatekeyOpening)),
Previous_Year AS (
    SELECT Opening_Year, Total_Restaurants, LAG(Total_Restaurants) OVER (ORDER BY Opening_Year) AS Previous_Year_Restaurants
    FROM Yearly_Opening)
SELECT Opening_Year, Total_Restaurants, Previous_Year_Restaurants,
       CONCAT(ROUND((Total_Restaurants - Previous_Year_Restaurants) * 100.0 / NULLIF(Previous_Year_Restaurants, 0), 1), '%') AS YoY_Growth
FROM Previous_Year
ORDER BY Opening_Year;

-- Q30) Top 5 cities by restaurant openings per year
WITH City_Openings AS (
    SELECT City, YEAR(DatekeyOpening) AS Opening_Year, COUNT(*) AS Total_Restaurants FROM zomato GROUP BY City, YEAR(DatekeyOpening)),
Ranking AS (
    SELECT City, Opening_Year, Total_Restaurants,
           DENSE_RANK() OVER (PARTITION BY Opening_Year ORDER BY Total_Restaurants DESC) AS Top_Ranking
    FROM City_Openings)
SELECT City, Opening_Year, Total_Restaurants, Top_Ranking
FROM Ranking
WHERE Top_Ranking <= 5
ORDER BY Opening_Year, Top_Ranking, City;

-- Q31) Restaurant openings by year and quarter (calendar table)
SELECT k.CalYear AS Opening_Year, k.CalQuarter AS Quarter, COUNT(*) AS Total_Restaurants
FROM zomato z JOIN calendar k ON k.CalDate = z.DatekeyOpening
GROUP BY k.CalYear, k.CalQuarter
ORDER BY k.CalYear, k.CalQuarter;

-- Q32) Restaurant openings by financial year, April-March (calendar table)
SELECT k.FinancialYear, COUNT(*) AS Total_Restaurants
FROM zomato z JOIN calendar k ON k.CalDate = z.DatekeyOpening
GROUP BY k.FinancialYear
ORDER BY k.FinancialYear;

-- =====================================================================================================
-- PART 5  FINAL CHECK
-- =====================================================================================================
SELECT Check_Name, Expected, Actual, IF(Expected = Actual, 'PASS', 'FAIL') AS Result
FROM (
    SELECT 1 AS id, 'Total restaurants' AS Check_Name, '9551' AS Expected, CAST(COUNT(*) AS CHAR) AS Actual FROM zomato
    UNION ALL SELECT 2, 'Localities (locality + city)', '1265', CAST(COUNT(DISTINCT LocalityCity) AS CHAR) FROM zomato
    UNION ALL SELECT 3, 'Cuisines offered', '145', CAST(COUNT(DISTINCT Cuisine) AS CHAR) FROM zomato_cuisine WHERE Cuisine <> 'Not Specified'
    UNION ALL SELECT 4, 'Average rating (rated)', '3.44', CAST(ROUND(AVG(RatingValid), 2) AS CHAR) FROM zomato
    UNION ALL SELECT 5, 'North Indian restaurants', '3960', CAST(COUNT(*) AS CHAR) FROM zomato_cuisine WHERE Cuisine = 'North Indian'
    UNION ALL SELECT 6, 'Cost bucket INR 0-500', '5282', CAST(SUM(AverageCostForTwo_INR <= 500) AS CHAR) FROM zomato
    UNION ALL SELECT 7, 'High Performing', '1902', CAST(SUM(Segment = 'High Performing') AS CHAR) FROM zomato
    UNION ALL SELECT 8, 'Hidden Potential', '935', CAST(SUM(Segment = 'Hidden Potential') AS CHAR) FROM zomato
    UNION ALL SELECT 9, 'At Risk', '1901', CAST(SUM(Segment = 'At Risk') AS CHAR) FROM zomato
    UNION ALL SELECT 10, 'Filter: India + New Delhi', '5473', CAST(COUNT(*) AS CHAR) FROM zomato WHERE CountryCode = 1 AND City = 'New Delhi'
    UNION ALL SELECT 11, 'Filter: United States + price range 3', '110', CAST(COUNT(*) AS CHAR) FROM zomato WHERE CountryCode = 216 AND PriceRange = 3
    UNION ALL SELECT 12, 'Filter: Chinese + online delivery Yes', '889', CAST(COUNT(*) AS CHAR) FROM zomato
              WHERE HasOnlineDelivery = 'Yes' AND RestaurantID IN (SELECT RestaurantID FROM zomato_cuisine WHERE Cuisine = 'Chinese')
    UNION ALL SELECT 13, 'Filter: opened 2015 + table booking Yes', '121', CAST(COUNT(*) AS CHAR) FROM zomato WHERE YEAR(DatekeyOpening) = 2015 AND HasTableBooking = 'Yes'
    UNION ALL SELECT 14, 'Filter: UAE + Dubai', '20', CAST(COUNT(*) AS CHAR) FROM zomato WHERE CountryCode = 214 AND City = 'Dubai'
    UNION ALL SELECT 15, 'Filter: India + Italian + price range 4', '98', CAST(COUNT(*) AS CHAR) FROM zomato
              WHERE CountryCode = 1 AND PriceRange = 4 AND RestaurantID IN (SELECT RestaurantID FROM zomato_cuisine WHERE Cuisine = 'Italian')
) checks
ORDER BY id;
