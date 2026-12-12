//+------------------------------------------------------------------+
//| PowerOfStocks 5 EMA SELL EA                                      |
//| MetaTrader 5 Expert Advisor                                     |
//+------------------------------------------------------------------+
#property strict
#property version "1.00"

#include <Trade/Trade.mqh>

CTrade trade;

input double RiskPercent = 0.5;
input int EMAPeriod = 5;
input double PartialClosePercent = 50.0;
input double InitialRR = 3.0;
input double FinalRR = 5.0;

int emaHandle = INVALID_HANDLE;

int OnInit()
{
   emaHandle = iMA(_Symbol, PERIOD_M5, EMAPeriod, 0, MODE_EMA, PRICE_CLOSE);

   if(emaHandle == INVALID_HANDLE)
      return INIT_FAILED;

   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(emaHandle != INVALID_HANDLE)
      IndicatorRelease(emaHandle);
}

void OnTick()
{
   // Strategy implementation will be added next.
}
