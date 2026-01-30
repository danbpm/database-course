-- общая таблица всех клиентов 
CREATE TABLE clients (
    client_id SERIAL PRIMARY KEY,
    client_type VARCHAR(10) NOT NULL CHECK (client_type IN ('individual', 'legal')),
    name VARCHAR(100) NOT NULL,
    phone VARCHAR(20) NOT NULL,
    email VARCHAR(100) NOT NULL
);

-- юр. лица (содержит дополнительные атрибуты клиента-юр.лица и вынесена в отдельную тыблицу, чтобы поддержать 3НФ и избавиться от транизитивной зависимости от clients.client_type)
CREATE TABLE legal_entities (
    client_id INTEGER PRIMARY KEY REFERENCES clients(client_id) ON DELETE CASCADE,
    contact_person VARCHAR(100) NOT NULL,
    inn VARCHAR(12) NOT NULL,
    kpp VARCHAR(9),
    legal_address VARCHAR(200) NOT NULL
);

-- физически лица (аналогично юр. лицам)
CREATE TABLE individuals (
    client_id INTEGER PRIMARY KEY REFERENCES clients(client_id) ON DELETE CASCADE,
    passport_series VARCHAR(4),
    passport_number VARCHAR(6)
);

/* Возможная проблема: сейчас конкретный клиент может быть и в таблице для физ. лица и для юр.лица. Необходим контроль с помощью триггера либо 
на уровне приложения. */

-- водители
CREATE TABLE drivers (
	driver_id SERIAL PRIMARY KEY, 
	name VARCHAR(120) NOT NULL,
	phone VARCHAR(20) NOT NULL,
	license_number VARCHAR(20) UNIQUE NOT NULL, 
	experience_years INTEGER NOT NULL CHECK (experience_years > 2)
);


-- типы прицепов
CREATE TABLE trailer_types (
	type_id SERIAL PRIMARY KEY,
	type_name VARCHAR(20) NOT NULL DEFAULT 'tent',
	CONSTRAINT chk_trailer_type CHECK (
		type_name IN (
			'tent',			-- обычный прицеп, накрытый тентом 
			'isothermal',   -- прицеп, имеющий теплоизоляцию
			'refrigerator'  -- прицеп холодильник 
			)  
	)
);

-- парк грузовиков (для простоты считаем, что грузовик и прицеп неразделимы)
CREATE TABLE trucks (
	truck_id SERIAL PRIMARY KEY,
	plate_number VARCHAR(12) UNIQUE NOT NULL,   
	model VARCHAR(50) NOT NULL,                
	capacity_tons NUMERIC(5,2) NOT NULL CHECK (capacity_tons > 0), 
	volume_m3 NUMERIC(5,2) NOT NULL CHECK (volume_m3 > 0),  
	year INTEGER CHECK (year BETWEEN 1980 AND EXTRACT(YEAR FROM CURRENT_DATE)),
	trailer_type_id INTEGER NOT NULL REFERENCES trailer_types(type_id) ON DELETE RESTRICT,
	status VARCHAR(20) NOT NULL CHECK (
		status IN (
			'operational',  -- готов к поездке
			'broken',  		-- сломан
			'under_repair', -- в ремонте 
			'maintenance'   -- на тех.обслуживании
			)
		)
);

-- заказ на перевозку (бизнес-процесс)
CREATE TABLE orders (
	order_id SERIAL PRIMARY KEY,
	client_id INTEGER NOT NULL REFERENCES clients(client_id) ON DELETE RESTRICT,
	created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
	loading_address VARCHAR(150) NOT NULL,				-- адрес загрузки
	requested_loading_date TIMESTAMPTZ NOT NULL,		-- требуемая дата загрузки
	unloading_address VARCHAR(150) NOT NULL,			-- адрес выгрузки
	requested_unloading_date TIMESTAMPTZ NOT NULL,		-- требуемая дата выгрузки
	total_cost NUMERIC(10,2) NOT NULL CHECK (total_cost >= 0),
	status VARCHAR(20) NOT NULL DEFAULT 'new' CHECK (
		status IN ('new', 'completed', 'cancelled')    
	),
	CONSTRAINT chk_order_dates CHECK (requested_unloading_date > requested_loading_date)
);


/* 
(requested_loading_address, requested_unloading_address) явно коррелирует с  orders.total_cost, а также shipments.distance_km. 
Данная корреляция не нарушает 3НФ(БКНФ) данного отношения. Однако, выбор данных свойств в качестве атрибутов таблицы orders приводит к дублированию данных. 
Возможно, мы часто работаем с одним и тем же клиентом, и осуществляем регулярные перевозки для него по адресам его складов => 
дублирование данных адресов складов. Видно, что (requested_loading_address, requested_unloading_address) соответствуют неучтенной отдельной сущности такой, 
как маршрут. И маршрут почти наверняка связан с клиентом. Это говорит о том, что семантическое дублирование данных и как следствие аномалии обновления - проблема, 
возникающая не только из-за функциональных зависимостей, но и из-за некорректного моделирования предметной области.
*/


-- грузы
CREATE TABLE cargoes (
	cargo_id SERIAL PRIMARY KEY,
	order_id INTEGER NOT NULL REFERENCES orders(order_id) ON DELETE CASCADE,
	required_trailer_type_id INTEGER NOT NULL REFERENCES trailer_types(type_id) ON DELETE RESTRICT,		-- требуемый класс прицепа при перевозке данного товара
	description VARCHAR(200) NOT NULL,
	weight_kg NUMERIC(8,2) NOT NULL CHECK (weight_kg > 0),
	volume_m3 NUMERIC(6,2) NOT NULL CHECK (volume_m3 >= 0)  
);


-- перевозка (логистический-процесс)
CREATE TABLE shipments (
	shipment_id SERIAL PRIMARY KEY, 
	order_id INTEGER NOT NULL UNIQUE REFERENCES orders(order_id) ON DELETE RESTRICT,
	truck_id INTEGER NOT NULL REFERENCES trucks(truck_id) ON DELETE RESTRICT,
	driver_id INTEGER NOT NULL REFERENCES drivers(driver_id) ON DELETE RESTRICT,
	status VARCHAR(20) DEFAULT 'scheduled' CHECK (
		status IN ('scheduled', 'in_transit', 'completed', 'failed')
	), 
	departure_time TIMESTAMPTZ NOT NULL,  
	arrival_time TIMESTAMPTZ,
	distance_km INTEGER CHECK (distance_km > 0),
	CONSTRAINT chk_shipment_times CHECK (
		arrival_time IS NULL OR arrival_time > departure_time
	)
);

COMMENT ON COLUMN shipments.status IS 
'Статус семантически выводится из последнего события в shipments_events. Например, статус completed соответствует окончанию разгрузки из shipment_events.
Это не нарушает 3НФ(НФБК) данного отношения, однако может приводить к аномалиям и несогласованности этих двух таблиц: статус может не соответствовать положению из журнала.
Такая умышленная денормализация упрощает некоторые запросы.';

-- журнал перевозок 
CREATE TABLE shipment_events (
	event_id SERIAL PRIMARY KEY,
	shipment_id INTEGER NOT NULL REFERENCES shipments(shipment_id) ON DELETE CASCADE, 
	event_type VARCHAR(30) NOT NULL CHECK (
		event_type IN (
			'awaiting_loading',		-- ожидание загрузки
			'loading_started',		-- загрузка началась
			'loading_completed',	-- загрузка завершена
			'departure',			-- выезд
			'arrival',  			-- прибытие
			'awaiting_unloading',   -- ожидание выгрузки
			'unloading_started',    -- выгрузка началась
			'unloading_completed',  -- выгрузка завершилась
			'delay', 				-- простой
			'problem'				-- проблема (ДТП, поломка)
		)
	), 
	event_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
	location VARCHAR(100),
	notes TEXT
);