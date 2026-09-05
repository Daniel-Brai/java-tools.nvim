package com.example.shop;

import java.util.Objects;

class Outer {
    final class Money {
        private final long amount;
        private final String currency;

        Money(long amount, String currency) {
            this.amount = amount;
            this.currency = currency;
        }

        public long amount() {
            return amount;
        }

        public String currency() {
            return this.currency;
        }

        long doubled() {
            return amount * 2;
        }

        @Override
        public boolean equals(Object other) {
            if (!(other instanceof Money)) {
                return false;
            }
            Money money = (Money) other;
            return amount == money.amount && currency.equals(money.currency);
        }

        @Override
        public int hashCode() {
            return Objects.hash(amount, currency);
        }

        @Override
        public String toString() {
            return "Money " + amount + currency;
        }
    }
}
