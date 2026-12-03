# Kalki Gaming Cafe website

This is a mobile-friendly starter website for Kalki Gaming Cafe.

## Included
- Responsive dark neon gaming cafe website
- PC / PS5 / movie-room booking form
- Supabase email sign-up and login
- Customer booking list and coin wallet
- Customer redeem-code list
- Google Maps link supplied by the owner
- SQL setup for row-level security, overlap protection, booking RPC, owner-only coin awards and Kalki-issued vouchers

## Before going live
1. In Supabase Dashboard, open Project Settings → API.
2. Copy the Project URL and the `anon` / publishable public key.
3. In `index.html`, replace `PASTE_YOUR_SUPABASE_PROJECT_URL` and `PASTE_YOUR_SUPABASE_ANON_PUBLIC_KEY`.
4. In Supabase SQL Editor, run `supabase_setup.sql`.
5. Create your owner account on the website, then copy its UUID from Authentication → Users.
6. Follow the OWNER SETUP SQL comment at the bottom of `supabase_setup.sql` to add the owner UUID to `admin_users`.
7. Publish the files using GitHub Pages or Vercel.

## Important
- Never put a Supabase `service_role` secret in browser code.
- Bookings are requests with `pending` status until the owner confirms them.
- No payment gateway is included.
- Coins are awarded only by the owner after a completed booking.
- Redeem codes generated here are Kalki-issued vouchers only. Amazon/Flipkart discounts require official partner-issued codes or an authorized integration.
- Add actual prices, opening hours, phone number, refund/cancellation rules and owner contact details before launch.
- Verify SQL in a test project before accepting real customers.
