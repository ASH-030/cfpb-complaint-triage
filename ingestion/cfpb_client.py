import time
import requests
import argparse
import logging
from datetime import datetime
from uuid import uuid4


BASE_URL = "https://www.consumerfinance.gov/data-research/consumer-complaints/search/api/v1/"
s = requests.Session()


def cfpb_request(url, params=None, timeout=30):
    """Fetch one page from the CFPB API and return its JSON."""
    for attempt in range(1, 4):
        try:
            response = s.get(url, params=params, timeout=timeout)
            response.raise_for_status()
            return response.json()

        except (requests.exceptions.Timeout, requests.exceptions.ConnectionError) as error:
            if attempt == 3:
                logging.error(f"Request failed after 3 attempts: {error}")
                raise

            print(f"{type(error).__name__}. Retrying in {attempt} second(s).")
            time.sleep(attempt)

        except requests.exceptions.HTTPError as error:
            status = error.response.status_code
            retryable_statuses = {429, 500, 502, 503, 504}

            if status not in retryable_statuses or attempt == 3:
                logging.error(f"HTTP {status} or all three attempts exhausted.")
                raise

            print(f"HTTP {status}. Retrying in {attempt} second(s).")
            time.sleep(attempt)


def fetch_all_complaints(url, params, timeout=30,batch_id=None):
    params = params.copy()
    all_responses = []
    seen_cursors = set()
    next_page = 2


    logging.info(f"Starting to fetch complaints for batch {batch_id} with parameters: {params}")

    while True:
        response = cfpb_request(url, params=params, timeout=timeout)

        try:
            results = response["hits"]["hits"]
            expected_total = response["hits"]["total"]["value"]
        except (KeyError, TypeError) as error:
            raise RuntimeError("CFPB response is missing the complaint list or total.") from error

        if not isinstance(results, list):
            raise RuntimeError("CFPB response did not contain a valid complaint list.")

        all_responses.extend(results)

        logging.info(f"Fetched from {batch_id} page {next_page - 1} "
                    f"page_records={len(results)} total_records={len(all_responses)}"
        )

        if len(results) < params["size"] or len(all_responses) >= expected_total:
            break

        try:
            breakpoint = response["_meta"]["break_points"][str(next_page)]
            timestamp, complaint_id = breakpoint
        except (KeyError, TypeError, ValueError) as error:
            raise RuntimeError(f"Missing or invalid breakpoint for page {next_page}.") from error

        next_cursor = f"{timestamp}_{complaint_id}"

        if next_cursor in seen_cursors:
            raise RuntimeError(f"Pagination cursor repeated before page {next_page}.")

        seen_cursors.add(next_cursor)
        params["search_after"] = next_cursor
        params["frm"] = len(all_responses)
        next_page += 1

    fetched_total = len(all_responses)
    if fetched_total != expected_total:
        raise RuntimeError(
            f"Incomplete batch: fetched {fetched_total} of {expected_total} complaints."
        )

    try:
        unique_ids = set(item["_source"]["complaint_id"] for item in all_responses)
    except (KeyError, TypeError) as error:
        logging.error(f"Error extracting complaint IDs: {error}.")
        raise RuntimeError("A complaint is missing its ID or has an invalid ID.") from error

    if None in unique_ids or "" in unique_ids:
        logging.error(f"Found a complaint with a blank ID in batch {batch_id}.")
        raise RuntimeError("A complaint has a blank ID.")

    if len(unique_ids) != fetched_total:
        logging.error(f"Found {fetched_total - len(unique_ids)} duplicate complaint records in batch {batch_id}.")
        raise RuntimeError(
            f"Found {fetched_total - len(unique_ids)} duplicate complaint records."
        )
    
    logging.info(f"Successfully fetched {fetched_total} complaints for batch {batch_id}. All checks passed.")
    return all_responses






'''
    Main execution block of the script.
    It fetches complaints based on the provided command line arguments and prints the total number of complaints fetched.
'''


if __name__ == "__main__":

    '''
        Setting up command line arguments for the script.
        This allows users to specify the date range, product type, and page size for fetching complaints.
    '''

    parser = argparse.ArgumentParser(description="Fetch complaints from the CFPB API.")
    parser.add_argument('-dmin',"--date_min", type=str, required=True, metavar='<YYYY-MM-DD>', help="Minimum date (YYYY-MM-DD) for complaints.")
    parser.add_argument('-dmax',"--date_max", type=str, required=True, metavar='<YYYY-MM-DD>', help="Maximum date (YYYY-MM-DD) for complaints.")
    parser.add_argument('-p',"--product", type=str, default="Credit card", help="Product type for complaints (default: 'Credit card').")
    parser.add_argument('-s',"--size", type=int, default=100, help="Number of complaints per page (default: 100).")

    args = parser.parse_args()


    params = {
        "product": args.product,
        "date_received_min": datetime.fromisoformat(args.date_min).date(),
        "date_received_max": datetime.fromisoformat(args.date_max).date(),
        "sort": "created_date_asc",
        "size": args.size,
    }

    date_min = datetime.fromisoformat(args.date_min).date()
    date_max = datetime.fromisoformat(args.date_max).date()

    if date_min >= date_max:
        parser.error("The start date must be before the end date.")

    #Trying to use batch_id to identify the batch of complaints fetched from the CFPB API. This can be useful for logging and tracking purposes.
    batch_id = f"cfpb-{uuid4().hex}"
    
    logging.basicConfig(level=logging.INFO, format="%(asctime)s - %(message)s")

    complaints = fetch_all_complaints(BASE_URL, params, batch_id=batch_id)
