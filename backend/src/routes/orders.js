const crypto = require("crypto");
const express = require("express");
const pool = require("../config/database");
const authenticateToken = require("../middleware/auth");

const router = express.Router();

// GET USER ORDERS
router.get("/orders", authenticateToken, async (req, res) => {
    try {
        const result = await pool.query(
            `SELECT o.id, o.total::float8 AS total, o.status, o.created_at,
                    COALESCE(
                        json_agg(
                            json_build_object(
                                'name', p.name,
                                'quantity', oi.quantity,
                                'unit_price', oi.unit_price::float8
                            )
                        ) FILTER (WHERE oi.id IS NOT NULL),
                        '[]'
                    ) AS items
             FROM orders o
             LEFT JOIN order_items oi ON oi.order_id = o.id
             LEFT JOIN products p ON p.id = oi.product_id
             WHERE o.user_id = $1
             GROUP BY o.id
             ORDER BY o.created_at DESC`,
            [req.user.id]
        );

        res.json(result.rows);
    } catch (error) {
        console.error(error);
        res.status(500).json({ message: "Could not retrieve orders" });
    }
});

// CREATE ORDER FROM CART (IDEMPOTENT)
router.post("/orders", authenticateToken, async (req, res) => {
    const orderToken = req.body.idempotency_key || crypto.randomUUID();
    const client = await pool.connect();

    try {
        await client.query("BEGIN");

        const existingOrder = await client.query(
            "SELECT id, total::float8 AS total, status, created_at FROM orders WHERE order_token = $1",
            [orderToken]
        );
        if (existingOrder.rows.length > 0) {
            await client.query("COMMIT");
            return res.json(existingOrder.rows[0]);
        }

        const cartRes = await client.query(
            `SELECT c.product_id, c.quantity, p.name, p.price::float8 AS price, p.stock
             FROM cart_items c
             JOIN products p ON p.id = c.product_id
             WHERE c.user_id = $1
             FOR UPDATE OF p`,
            [req.user.id]
        );

        if (cartRes.rows.length === 0) {
            await client.query("ROLLBACK");
            return res.status(400).json({ message: "Cart is empty" });
        }

        let total = 0;
        for (const item of cartRes.rows) {
            if (item.stock < item.quantity) {
                await client.query("ROLLBACK");
                return res.status(400).json({ message: `Insufficient stock for ${item.name}` });
            }
            total += item.price * item.quantity;
        }

        const orderRes = await client.query(
            `INSERT INTO orders (user_id, order_token, total, status)
             VALUES ($1, $2, $3, 'confirmed')
             RETURNING id, total::float8 AS total, status, created_at`,
            [req.user.id, orderToken, total]
        );
        const order = orderRes.rows[0];

        for (const item of cartRes.rows) {
            await client.query(
                `INSERT INTO order_items (order_id, product_id, quantity, unit_price)
                 VALUES ($1, $2, $3, $4)`,
                [order.id, item.product_id, item.quantity, item.price]
            );
            await client.query(
                "UPDATE products SET stock = stock - $1 WHERE id = $2",
                [item.quantity, item.product_id]
            );
        }

        await client.query("DELETE FROM cart_items WHERE user_id = $1", [req.user.id]);
        await client.query("COMMIT");

        res.status(201).json(order);
    } catch (error) {
        await client.query("ROLLBACK");
        console.error(error);
        res.status(500).json({ message: "Could not create order" });
    } finally {
        client.release();
    }
});

module.exports = router;
