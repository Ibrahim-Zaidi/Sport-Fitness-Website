const express = require("express");
const pool = require("../config/database");
const authenticateToken = require("../middleware/auth");

const router = express.Router();

// GET CART
router.get("/cart", authenticateToken, async (req, res) => {
    try {
        const result = await pool.query(
            `SELECT c.product_id, p.name, p.price::float8 AS price, c.quantity
             FROM cart_items c
             JOIN products p ON p.id = c.product_id
             WHERE c.user_id = $1
             ORDER BY c.id`,
            [req.user.id]
        );

        const total = result.rows.reduce((sum, item) => sum + item.price * item.quantity, 0);
        res.json({ items: result.rows, total });
    } catch (error) {
        console.error(error);
        res.status(500).json({ message: "Could not retrieve cart" });
    }
});

// ADD TO CART
router.post("/cart", authenticateToken, async (req, res) => {
    try {
        const productId = Number(req.body.product_id);
        const quantity = Number(req.body.quantity ?? 1);

        if (!Number.isInteger(productId) || productId <= 0 || !Number.isInteger(quantity) || quantity <= 0) {
            return res.status(400).json({ message: "Invalid product_id or quantity" });
        }

        const productRes = await pool.query("SELECT id, stock FROM products WHERE id = $1", [productId]);
        if (productRes.rows.length === 0) {
            return res.status(404).json({ message: "Product not found" });
        }

        const existingRes = await pool.query(
            "SELECT quantity FROM cart_items WHERE user_id = $1 AND product_id = $2",
            [req.user.id, productId]
        );
        const newQty = (existingRes.rows[0]?.quantity || 0) + quantity;
        if (newQty > productRes.rows[0].stock) {
            return res.status(400).json({ message: "Insufficient stock" });
        }

        await pool.query(
            `INSERT INTO cart_items (user_id, product_id, quantity)
             VALUES ($1, $2, $3)
             ON CONFLICT (user_id, product_id)
             DO UPDATE SET quantity = cart_items.quantity + EXCLUDED.quantity`,
            [req.user.id, productId, quantity]
        );

        res.status(201).json({ message: "Added to cart" });
    } catch (error) {
        console.error(error);
        res.status(500).json({ message: "Could not update cart" });
    }
});

// REMOVE FROM CART
router.delete("/cart/:productId", authenticateToken, async (req, res) => {
    try {
        const productId = Number(req.params.productId);
        if (!Number.isInteger(productId) || productId <= 0) {
            return res.status(400).json({ message: "Invalid product ID" });
        }

        await pool.query(
            "DELETE FROM cart_items WHERE user_id = $1 AND product_id = $2",
            [req.user.id, productId]
        );

        res.json({ message: "Removed from cart" });
    } catch (error) {
        console.error(error);
        res.status(500).json({ message: "Could not remove item from cart" });
    }
});

module.exports = router;
