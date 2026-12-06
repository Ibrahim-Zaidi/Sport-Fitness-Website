const express = require("express");
const pool = require("../config/database");

const router = express.Router();

// GET ALL PRODUCTS
router.get("/products", async (req, res) => {
    try {
        const result = await pool.query(`
            SELECT
                p.id,
                p.name,
                p.description,
                p.price,
                p.stock,
                p.image_url,
                c.name AS category
            FROM products p
            LEFT JOIN categories c
                ON p.category_id = c.id
            ORDER BY p.id
        `);

        res.json({
            count: result.rows.length,
            products: result.rows
        });

    } catch (error) {
        console.error(error);

        res.status(500).json({
            message: "Could not retrieve products"
        });
    }
});

// GET ONE PRODUCT
router.get("/products/:id", async (req, res) => {
    try {
        const id = Number(req.params.id);

        if (!Number.isInteger(id) || id <= 0) {
            return res.status(400).json({
                message: "Invalid product ID"
            });
        }

        const result = await pool.query(
            `SELECT
                p.id,
                p.name,
                p.description,
                p.price,
                p.stock,
                p.image_url,
                c.name AS category
             FROM products p
             LEFT JOIN categories c
                ON p.category_id = c.id
             WHERE p.id = $1`,
            [id]
        );

        if (result.rows.length === 0) {
            return res.status(404).json({
                message: "Product not found"
            });
        }

        res.json(result.rows[0]);

    } catch (error) {
        console.error(error);

        res.status(500).json({
            message: "Could not retrieve product"
        });
    }
});

// GET ALL CATEGORIES
router.get("/categories", async (req, res) => {
    try {
        const result = await pool.query(
            "SELECT * FROM categories ORDER BY id"
        );

        res.json(result.rows);

    } catch (error) {
        console.error(error);

        res.status(500).json({
            message: "Could not retrieve categories"
        });
    }
});

module.exports = router;