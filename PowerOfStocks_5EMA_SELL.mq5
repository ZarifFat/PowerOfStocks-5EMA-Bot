
#property strict
#property version "1.10"
#property description "Power of Stocks 5 EMA SELL EA"

#include <Trade/Trade.mqh>

CTrade trade;

//---- Inputs
input ENUM_TIMEFRAMES SignalTF = PERIOD_M5;
input int EMA_Period = 5;
input double RiskPercent = 0.5;
input double PartialPercent = 50.0;
input double InitialRR = 3.0;
input double FinalRR = 5.0;
input double MaxDailyLossPercent = 2.0;
input int MaxTradesPerDay = 5;
input double MaxSpreadPoints = 80;
input int SlippagePoints = 30;
input ulong MagicNumber = 550055;

//---- Internal variables
int emaHandle = INVALID_HANDLE;
datetime lastBarTime = 0;

bool alertActive = false;
double alertHigh = 0;
double alertLow = 0;

//---- Volume normalization
double NormalizeVolume(double volume)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   if(step <= 0) return 0;

   int digits = 0;
   double temp = step;

   while(temp < 1.0 && digits < 8)
   {
      temp *= 10.0;
      digits++;
   }

   volume = MathFloor(volume / step) * step;
   volume = NormalizeDouble(volume, digits);

   if(volume < minVol) return 0;

   return volume;
}

//---- Daily statistics
void GetDailyStats(double &dailyPL, int &trades)
{
   dailyPL = 0;
   trades = 0;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0;
   dt.min = 0;
   dt.sec = 0;

   datetime start = StructToTime(dt);

   if(!HistorySelect(start, TimeCurrent()))
      return;

   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0) continue;

      if(HistoryDealGetInteger(deal, DEAL_MAGIC) != (long)MagicNumber)
         continue;

      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol)
         continue;

      dailyPL += HistoryDealGetDouble(deal, DEAL_PROFIT);
      dailyPL += HistoryDealGetDouble(deal, DEAL_SWAP);
      dailyPL += HistoryDealGetDouble(deal, DEAL_COMMISSION);

      ENUM_DEAL_ENTRY entry =
         (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);

      if(entry == DEAL_ENTRY_IN || entry == DEAL_ENTRY_INOUT)
         trades++;
   }
}

//---- Open position check
bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0) continue;

      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == (long)MagicNumber)
         return true;
   }

   return false;
}

//---- Calculate lot size
double CalculateLot(double entry, double sl)
{
   double riskMoney =
      AccountInfoDouble(ACCOUNT_EQUITY) * RiskPercent / 100.0;

   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   double distance = MathAbs(sl - entry);

   if(tickSize <= 0 || tickValue <= 0 || distance <= 0)
      return 0;

   double lossPerLot = (distance / tickSize) * tickValue;

   if(lossPerLot <= 0) return 0;

   double lots = riskMoney / lossPerLot;

   double maxVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   lots = MathMin(lots, maxVol);

   return NormalizeVolume(lots);
}

//---- Find EA position ticket
ulong FindPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0) continue;

      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == (long)MagicNumber)
         return ticket;
   }

   return 0;
}

//---- SELL execution
void ExecuteSell()
{
   if(HasOpenPosition()) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(bid <= 0 || ask <= 0) return;

   double spread = (ask - bid) / _Point;

   if(spread > MaxSpreadPoints) return;

   if(bid >= alertLow) return;

   double sl = alertHigh;
   double risk = sl - bid;

   if(risk <= 0) return;

   int stopsLevel =
      (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);

   if(risk < stopsLevel * _Point)
      return;

   double tp = bid - (FinalRR * risk);

   if(tp <= 0 || tp >= bid)
      return;

   double lots = CalculateLot(bid, sl);

   if(lots <= 0) return;

   double minVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   if(lots < minVol) return;

   double dailyPL;
   int trades;

   GetDailyStats(dailyPL, trades);

   if(trades >= MaxTradesPerDay) return;

   double maxLoss =
      AccountInfoDouble(ACCOUNT_BALANCE) *
      MaxDailyLossPercent / 100.0;

   if(dailyPL <= -maxLoss) return;

   bool result = trade.Sell(
      lots,
      _Symbol,
      0.0,
      NormalizeDouble(sl, _Digits),
      NormalizeDouble(tp, _Digits),
      "PowerStocks_5EMA_SELL"
   );

   if(result &&
      (trade.ResultRetcode() == TRADE_RETCODE_DONE ||
       trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
   {
      ulong ticket = FindPosition();

      if(ticket > 0)
      {
         double actualEntry =
            PositionGetDouble(POSITION_PRICE_OPEN);

         double actualSL =
            PositionGetDouble(POSITION_SL);

         double actualRisk = actualSL - actualEntry;

         if(actualRisk > 0)
         {
            GlobalVariableSet(
               "POS5_RISK_" + (string)ticket,
               actualRisk
            );
         }
      }

      alertActive = false;

      Print("SELL executed. Lots: ", lots);
   }
   else
   {
      Print("SELL failed: ", trade.ResultRetcodeDescription());
   }
}

//---- Manage partial profit and break-even
void ManagePositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0) continue;

      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;

      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber)
         continue;

      if(PositionGetInteger(POSITION_TYPE) != POSITION_TYPE_SELL)
         continue;

      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double volume = PositionGetDouble(POSITION_VOLUME);

      string riskKey = "POS5_RISK_" + (string)ticket;
      string partialKey = "POS5_PARTIAL_" + (string)ticket;

      double risk = 0;

      if(GlobalVariableCheck(riskKey))
         risk = GlobalVariableGet(riskKey);
      else if(sl > entry)
      {
         risk = sl - entry;
         GlobalVariableSet(riskKey, risk);
      }

      if(risk <= 0) continue;

      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      double target3R = entry - (InitialRR * risk);
      double target5R = entry - (FinalRR * risk);

      bool partialDone =
         GlobalVariableCheck(partialKey) &&
         GlobalVariableGet(partialKey) > 0.5;

      // At 3R: close partial position
      if(!partialDone && ask <= target3R)
      {
         double minVol =
            SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

         double closeVolume =
            NormalizeVolume(volume * PartialPercent / 100.0);

         if(closeVolume > 0 &&
            volume - closeVolume >= minVol)
         {
            bool closed =
               trade.PositionClosePartial(ticket, closeVolume);

            if(closed &&
               (trade.ResultRetcode() == TRADE_RETCODE_DONE ||
                trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
            {
               GlobalVariableSet(partialKey, 1.0);
               Print("3R partial profit booked.");
               partialDone = true;
            }
            else
            {
               Print("Partial close failed: ",
                     trade.ResultRetcodeDescription());
            }
         }
         else
         {
            Print("Cannot partial close: volume below broker limits.");
         }
      }

      // After partial close: move remaining SL to break-even
      if(partialDone)
      {
         if(PositionSelectByTicket(ticket))
         {
            double currentSL =
               PositionGetDouble(POSITION_SL);

            double currentTP =
               PositionGetDouble(POSITION_TP);

            // For SELL, never loosen an already better SL.
            if(currentSL == 0 || currentSL > entry)
            {
               bool modified =
                  trade.PositionModify(
                     ticket,
                     NormalizeDouble(entry, _Digits),
                     currentTP
                  );

               if(modified &&
                  trade.ResultRetcode() == TRADE_RETCODE_DONE)
               {
                  Print("Remaining position SL moved to BREAK-EVEN.");
               }
               else
               {
                  Print("BE modification pending: ",
                        trade.ResultRetcodeDescription());
               }
            }
         }
      }
   }
}

//---- Process completed candle
void ProcessNewBar()
{
   MqlRates candle[];
   double ema[];

   ArraySetAsSeries(candle, true);
   ArraySetAsSeries(ema, true);

   if(CopyRates(_Symbol, SignalTF, 1, 1, candle) != 1)
      return;

   if(CopyBuffer(emaHandle, 0, 1, 1, ema) != 1)
      return;

   double low = candle[0].low;
   double high = candle[0].high;
   double emaValue = ema[0];

   // Existing alert candle update
   if(alertActive)
   {
      // If previous candle already broke the alert low,
      // cancel rather than entering late.
      if(low <= alertLow)
      {
         alertActive = false;
         return;
      }

      // Update only if entire candle stays above EMA
      if(low > emaValue)
      {
         alertLow = low;
         alertHigh = high;
      }
      else
      {
         alertActive = false;
      }

      return;
   }

   // New no-touch alert candle
   if(low > emaValue)
   {
      alertLow = low;
      alertHigh = high;
      alertActive = true;

      Print("New 5 EMA SELL alert candle detected.");
   }
}

//---- Initialization
int OnInit()
{
   if(_Period != SignalTF)
      Print("Attach EA to M5 chart for intended setup.");

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);

   emaHandle = iMA(
      _Symbol,
      SignalTF,
      EMA_Period,
      0,
      MODE_EMA,
      PRICE_CLOSE
   );

   if(emaHandle == INVALID_HANDLE)
      return INIT_FAILED;

   lastBarTime = 0;

   Print("Power of Stocks 5 EMA SELL EA initialized.");

   return INIT_SUCCEEDED;
}

//---- Shutdown
void OnDeinit(const int reason)
{
   if(emaHandle != INVALID_HANDLE)
      IndicatorRelease(emaHandle);
}

//---- Main execution
void OnTick()
{
   ManagePositions();

   datetime currentBar = iTime(_Symbol, SignalTF, 0);

   if(currentBar != lastBarTime)
   {
      lastBarTime = currentBar;
      ProcessNewBar();
   }

   if(alertActive && !HasOpenPosition())
      ExecuteSell();
}
