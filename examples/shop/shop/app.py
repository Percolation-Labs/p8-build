"""Composition root. The only place where real parts are wired together. Owned by the join stage."""
from shop.api.interface import Api


def build_app(path: str = ":memory:") -> Api:
    from shop.aspects._impl import MemoryLog, SystemClock
    from shop.api._impl import build as build_api
    from shop.money._impl import build as build_money
    from shop.orders._impl import build as build_orders
    from shop.payments._impl import build as build_payments
    from shop.stock._impl import build as build_stock
    from shop.store._impl import build as build_store

    clock, log = SystemClock(), MemoryLog()
    money = build_money()
    store = build_store(path)
    stock = build_stock(store, log)
    payments = build_payments(store, clock, log)
    orders = build_orders(store, stock, payments, clock, log, money)
    return build_api(orders, stock, payments, log, money)
