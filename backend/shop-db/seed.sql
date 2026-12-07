INSERT INTO categories (name) VALUES ('Supplements'), ('Equipment'), ('Clothing');

INSERT INTO products (category_id, name, description, price, stock) VALUES
(1, 'Whey Protein 2kg',      'Chocolate, 25g protein per serving', 45.00, 50),
(1, 'Creatine 500g',         'Monohydrate, unflavoured',           22.00, 80),
(1, 'BCAA 300g',             'Lemon flavour',                      19.50, 40),
(2, 'Adjustable Dumbbells',  '2 x 20kg set',                       120.00, 15),
(2, 'Yoga Mat',              '6mm non-slip',                       18.00, 60),
(2, 'Resistance Bands Set',  '5 levels',                           14.00, 70),
(2, 'Jump Rope',             'Speed rope',                         9.00, 100),
(2, 'Kettlebell 12kg',       'Cast iron',                          35.00, 25),
(3, 'Running Shoes',         'Lightweight, size 40-45',            65.00, 30),
(3, 'Training T-Shirt',      'Breathable, size S-XL',              15.00, 120);

-- Product photos served by the frontend Nginx (frontend/images, Unsplash License)
UPDATE products SET image_url = '/images/' || CASE name
  WHEN 'Whey Protein 2kg'     THEN 'whey-protein'
  WHEN 'Creatine 500g'        THEN 'creatine'
  WHEN 'BCAA 300g'            THEN 'bcaa'
  WHEN 'Adjustable Dumbbells' THEN 'adjustable-dumbbells'
  WHEN 'Yoga Mat'             THEN 'yoga-mat'
  WHEN 'Resistance Bands Set' THEN 'resistance-bands'
  WHEN 'Jump Rope'            THEN 'jump-rope'
  WHEN 'Kettlebell 12kg'      THEN 'kettlebell'
  WHEN 'Running Shoes'        THEN 'running-shoes'
  WHEN 'Training T-Shirt'     THEN 'training-tshirt'
END || '.jpg';
