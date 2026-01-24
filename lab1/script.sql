-- 1 
SELECT account_id, client_id, account_type, currency, opened_at, status 
FROM accounts 
WHERE status = 'active'
	AND currency = 'EUR' 
	AND opened_at > '2024-01-01'
ORDER BY opened_at;

-- 2
SELECT full_name, account_type, currency, status 
FROM clients JOIN accounts USING (client_id)
ORDER BY full_name, currency, account_type;


-- 3 
-- Допустимо использовать все атрибуты таблицы 'clients' без их перечисления в GROUP BY, поскольку client_id является первичным ключом.  
SELECT client_id, full_name, phone, email, created_at, COUNT(account_id) AS accounts_num
FROM clients LEFT JOIN accounts USING (client_id)
GROUP BY client_id
ORDER BY client_id;

-- 4
SELECT client_id, full_name, phone, email, created_at
FROM clients JOIN accounts USING (client_id)
WHERE status = 'active'
GROUP BY client_id
HAVING COUNT(*) > 2;

-- 5
-- Будем искать среднее по входящим операциям в каждой валюте, поскольку усреднять сумму входящих операций в различных валютах некорректно. 
/* Используем LEFT JOIN и COALESCE для корректного поиска среднего. Необходимо учитывать и тех пользователей, у которых нет входящих операций, 
для поиска среднего.*/  
WITH account_incoming AS (
    SELECT 
        a.account_id,
        a.currency,
        COALESCE(SUM(t.amount), 0) AS total_in
    FROM accounts a
    LEFT JOIN transactions t 
        ON a.account_id = t.account_id
        AND t.txn_type IN ('deposit', 'transfer_in')
    GROUP BY a.account_id, a.currency  -- ← обязательно currency!
),
avg_by_currency AS (
    SELECT currency, AVG(total_in) AS average
    FROM account_incoming
    GROUP BY currency
)
SELECT ai.account_id, ai.currency, ai.total_in
FROM account_incoming ai
JOIN avg_by_currency abc ON ai.currency = abc.currency
WHERE ai.total_in > abc.average;

-- 6 
/* Поскольку счета клиентов могут быть в различных валютах, то искать оборот, суммируя количества средств по всем транзакциям по всем 
счетам клиента некорректно. Необходимо либо переводить все транзакции в некоторую "базовую" валюту(необходимо иметь таблицу с текущим курсом валют),
либо можно ограничиться топ-5 клиентов по обороту в какой-либо фиксированной валюте, что и будет проделано. */

SELECT client_id, full_name, SUM(amount) AS total_amount
FROM clients JOIN accounts USING (client_id) 
JOIN transactions USING (account_id)
WHERE currency = 'EUR' 
	AND txn_date >= '2025-01-01'
	AND txn_date < '2026-01-01'
GROUP BY client_id, full_name
ORDER BY total_amount DESC
LIMIT 5;


-- 7 
WITH client_transactions AS (
	SELECT c.client_id, c.full_name, COUNT(transaction_id) AS transactions_num
	FROM clients c 
	LEFT JOIN accounts a ON a.client_id = c.client_id
	LEFT JOIN transactions t ON a.account_id = t.account_id 
		AND t.txn_date >= NOW() - INTERVAL '90 days'
	GROUP BY c.client_id, c.full_name
)
SELECT client_id, full_name, 
	CASE 
		WHEN transactions_num = 0 THEN 'inactive'
		WHEN transactions_num <= 5 THEN 'low'
		WHEN transactions_num <= 20 THEN 'medium'
		ELSE 'high'
	END AS activity
FROM client_transactions
ORDER BY client_id;


-- 8 
SELECT l.loan_id, l.client_id, l.principal, l.interest_rate, l.start_date, l.end_date, l.status, COALESCE(SUM(lp.amount), 0) AS total_paid
FROM loans l 
LEFT JOIN loan_payments lp 
	ON l.loan_id = lp.loan_id
	AND lp.status = 'success'
GROUP BY l.loan_id
HAVING COALESCE(SUM(lp.amount), 0) < 0.5 * l.principal;

-- 9
SELECT cl.full_name, a.account_id, c.issued_at, c.expires_at
FROM cards c 
JOIN accounts a ON c.account_id = a.account_id
JOIN clients cl ON a.client_id = cl.client_id
WHERE c.status = 'active';

-- 10
SELECT a.account_id, COUNT(t.transaction_id) AS total_operations,
    COALESCE(SUM(
        CASE 
            WHEN t.txn_type IN ('withdrawal', 'transfer_out', 'fee') 
            THEN t.amount 
            ELSE 0 
        END
    ), 0) AS total_debits
FROM accounts a
LEFT JOIN transactions t ON a.account_id = t.account_id
GROUP BY a.account_id
ORDER BY a.account_id;
 

