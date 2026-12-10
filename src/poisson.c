#include "poisson.h"
#include <math.h>
#include <stdlib.h>
#include <limits.h>
unsigned int poisson_delay_seconds(double lambda){double u,s;if(lambda<=0)return 60U;u=((double)rand()+1.0)/((double)RAND_MAX+2.0);s=-log(u)*60.0/lambda;if(!isfinite(s)||s>(double)UINT_MAX)return UINT_MAX;if(s<1.0)return 1U;return (unsigned int)s;}
