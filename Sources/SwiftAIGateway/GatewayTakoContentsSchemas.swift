import Foundation
import SwiftAIProvider
import SwiftAITransport

// JSON Schemas emitted by @ai-sdk/gateway@4.0.163 for gateway.tools.takoContents().
let gatewayTakoContentsInputSchema = try! decodeJSONBody(Data(#"""
    {
      "$schema": "http://json-schema.org/draft-07/schema#",
      "type": "object",
      "properties": {
        "url": {
          "type": "string",
          "description": "The result to fetch: a Tako card's webpage_url or a web result's url, usually from Tako Search. A card URL returns the card's data, and any other URL returns the page's extracted text."
        },
        "mode": {
          "description": "Delivery mode. inline, the default, returns the content in the result. url returns a signed download link that expires after a few minutes; use it only when the application saves the content to a file. A url export without max_rows exports and bills the whole card, up to 100,000 rows.",
          "type": "string",
          "enum": [
            "inline",
            "url"
          ]
        },
        "content_format": {
          "description": "Serialization for Tako card data. card_json returns the card's own structure, and not every card type supports it. Web pages always return text.",
          "type": "string",
          "enum": [
            "card_json",
            "csv",
            "json_compact",
            "json_records"
          ]
        },
        "max_rows": {
          "description": "Maximum card rows to return and bill. A data surcharge applies per 1,000 exported rows; lower values reduce cost. In inline mode it defaults to and is capped at 2,000. A card with a date column keeps its newest rows. Web pages ignore it.",
          "type": "number"
        },
        "offset": {
          "description": "Card rows to skip before the export starts (0-100,000). Use it with max_rows to page through a long list, and stop when a call returns fewer rows than max_rows. Cards with a date column, sports cards, and card_json reject an offset above 0. Web pages ignore it.",
          "type": "number"
        },
        "max_chars": {
          "description": "Maximum characters of a web page's full extracted text (1-1,000,000). Omit it to return the whole page. It doesn't apply to highlights, which use highlights.max_characters. Tako cards ignore it.",
          "type": "number"
        },
        "highlights": {
          "description": "Return only the passages of a web page that answer query, instead of its full text. Tako cards reject it.",
          "type": "object",
          "properties": {
            "query": {
              "description": "The question the passages should answer. Omit it to get the page's leading passages.",
              "type": "string"
            },
            "max_characters": {
              "description": "Total characters across the returned passages (100-20,000). Defaults to 4,000.",
              "type": "number"
            }
          },
          "additionalProperties": false
        },
        "quote_only": {
          "description": "Return only the export's price (cost and export_pricing), without fetching content or charging for it. The quote is the most the export can cost, including any variable cost. Use it before a large export, or before exporting a card that can carry variable cost.",
          "type": "boolean"
        }
      },
      "required": [
        "url"
      ],
      "additionalProperties": false
    }
    """#.utf8))

let gatewayTakoContentsOutputSchema = try! decodeJSONBody(Data(#"""
    {
      "$schema": "http://json-schema.org/draft-07/schema#",
      "anyOf": [
        {
          "type": "object",
          "properties": {
            "request_id": {
              "type": "string"
            },
            "contents": {
              "type": "array",
              "items": {
                "type": "object",
                "properties": {
                  "content_format": {
                    "anyOf": [
                      {
                        "type": "string",
                        "enum": [
                          "card_json",
                          "csv",
                          "json_compact",
                          "json_records"
                        ]
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "cost": {
                    "type": "number"
                  },
                  "data": {
                    "type": [
                      "string",
                      "null"
                    ]
                  },
                  "records": {
                    "anyOf": [
                      {
                        "type": "array",
                        "items": {
                          "type": "object",
                          "propertyNames": {
                            "type": "string"
                          },
                          "additionalProperties": {
                            "anyOf": [
                              {
                                "anyOf": [
                                  {
                                    "type": "boolean"
                                  },
                                  {
                                    "type": "number"
                                  },
                                  {
                                    "type": "string"
                                  },
                                  {
                                    "type": "array",
                                    "items": {
                                      "type": "object",
                                      "propertyNames": {
                                        "type": "string"
                                      },
                                      "additionalProperties": {}
                                    }
                                  }
                                ]
                              },
                              {
                                "type": "null"
                              }
                            ]
                          }
                        }
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "dataset": {
                    "anyOf": [
                      {
                        "type": "object",
                        "properties": {
                          "columns": {
                            "type": "array",
                            "items": {
                              "type": "object",
                              "properties": {
                                "name": {
                                  "type": "string"
                                },
                                "type": {
                                  "type": "string"
                                },
                                "unit": {
                                  "type": [
                                    "string",
                                    "null"
                                  ]
                                }
                              },
                              "required": [
                                "name",
                                "type"
                              ],
                              "additionalProperties": false
                            }
                          },
                          "rows": {
                            "type": "array",
                            "items": {
                              "type": "array",
                              "items": {
                                "anyOf": [
                                  {
                                    "anyOf": [
                                      {
                                        "type": "boolean"
                                      },
                                      {
                                        "type": "number"
                                      },
                                      {
                                        "type": "string"
                                      },
                                      {
                                        "type": "array",
                                        "items": {
                                          "type": "object",
                                          "propertyNames": {
                                            "type": "string"
                                          },
                                          "additionalProperties": {}
                                        }
                                      }
                                    ]
                                  },
                                  {
                                    "type": "null"
                                  }
                                ]
                              }
                            }
                          },
                          "total_rows": {
                            "type": "number"
                          },
                          "truncated": {
                            "type": "boolean"
                          },
                          "ref": {
                            "type": "string"
                          },
                          "sources": {
                            "type": "array",
                            "items": {
                              "type": "object",
                              "properties": {
                                "name": {
                                  "type": "string"
                                },
                                "index": {
                                  "type": "string"
                                }
                              },
                              "required": [
                                "name"
                              ],
                              "additionalProperties": false
                            }
                          },
                          "provenance": {
                            "type": "string"
                          }
                        },
                        "required": [
                          "columns",
                          "rows",
                          "total_rows",
                          "truncated",
                          "ref",
                          "sources"
                        ],
                        "additionalProperties": {}
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "card_data": {
                    "anyOf": [
                      {
                        "type": "object",
                        "properties": {},
                        "additionalProperties": {}
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "card_data_schema": {
                    "anyOf": [
                      {
                        "type": "object",
                        "properties": {},
                        "additionalProperties": {}
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "url": {
                    "type": [
                      "string",
                      "null"
                    ]
                  },
                  "expires_at": {
                    "type": [
                      "string",
                      "null"
                    ]
                  },
                  "total_rows": {
                    "type": [
                      "number",
                      "null"
                    ]
                  },
                  "truncated": {
                    "type": "boolean"
                  },
                  "premium_rows": {
                    "anyOf": [
                      {
                        "type": "object",
                        "propertyNames": {
                          "type": "string"
                        },
                        "additionalProperties": {
                          "type": "number"
                        }
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "redacted_cells": {
                    "anyOf": [
                      {
                        "type": "object",
                        "propertyNames": {
                          "type": "string"
                        },
                        "additionalProperties": {
                          "type": "array",
                          "items": {
                            "type": "number"
                          }
                        }
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "total_matching": {
                    "type": [
                      "number",
                      "null"
                    ]
                  },
                  "export_pricing": {
                    "anyOf": [
                      {
                        "type": "object",
                        "properties": {
                          "baseline_usd": {
                            "type": "number"
                          },
                          "free_rows": {
                            "type": "number"
                          },
                          "max_rows_ceiling": {
                            "type": "number"
                          },
                          "row_cpm_usd": {
                            "type": "number"
                          },
                          "premium_row_cpm_usd": {
                            "anyOf": [
                              {
                                "type": "object",
                                "propertyNames": {
                                  "type": "string"
                                },
                                "additionalProperties": {
                                  "type": "number"
                                }
                              },
                              {
                                "type": "null"
                              }
                            ]
                          },
                          "variable_cost_max_usd": {
                            "type": [
                              "number",
                              "null"
                            ]
                          }
                        },
                        "required": [
                          "baseline_usd",
                          "max_rows_ceiling",
                          "row_cpm_usd"
                        ],
                        "additionalProperties": {}
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "manifest": {
                    "anyOf": [
                      {
                        "type": "array",
                        "items": {
                          "type": "object",
                          "properties": {
                            "dtype": {
                              "type": [
                                "string",
                                "null"
                              ]
                            },
                            "entity": {
                              "type": [
                                "string",
                                "null"
                              ]
                            },
                            "metric": {
                              "type": [
                                "string",
                                "null"
                              ]
                            },
                            "name": {
                              "type": [
                                "string",
                                "null"
                              ]
                            },
                            "unit": {
                              "type": [
                                "string",
                                "null"
                              ]
                            },
                            "premium_class": {
                              "type": [
                                "string",
                                "null"
                              ]
                            }
                          },
                          "additionalProperties": {}
                        }
                      },
                      {
                        "type": "null"
                      }
                    ]
                  },
                  "source_url": {
                    "type": "string"
                  },
                  "delivery": {
                    "type": "string"
                  },
                  "description": {
                    "type": [
                      "string",
                      "null"
                    ]
                  },
                  "offset": {
                    "type": [
                      "number",
                      "null"
                    ]
                  },
                  "premium": {
                    "type": "boolean"
                  }
                },
                "required": [
                  "source_url"
                ],
                "additionalProperties": {}
              }
            },
            "usage": {
              "anyOf": [
                {
                  "type": "object",
                  "properties": {
                    "total_cost_usd": {
                      "type": "number"
                    },
                    "compute": {
                      "anyOf": [
                        {
                          "type": "object",
                          "properties": {
                            "cost_usd": {
                              "type": "number"
                            }
                          },
                          "required": [
                            "cost_usd"
                          ],
                          "additionalProperties": {}
                        },
                        {
                          "type": "null"
                        }
                      ]
                    },
                    "data": {
                      "anyOf": [
                        {
                          "type": "object",
                          "properties": {
                            "cost_usd": {
                              "type": "number"
                            },
                            "datasets": {
                              "type": "number"
                            },
                            "data_points": {
                              "type": [
                                "number",
                                "null"
                              ]
                            }
                          },
                          "required": [
                            "cost_usd",
                            "datasets"
                          ],
                          "additionalProperties": {}
                        },
                        {
                          "type": "null"
                        }
                      ]
                    },
                    "variable_cost": {
                      "anyOf": [
                        {
                          "type": "object",
                          "properties": {
                            "cost_usd": {
                              "type": "number"
                            }
                          },
                          "required": [
                            "cost_usd"
                          ],
                          "additionalProperties": {}
                        },
                        {
                          "type": "null"
                        }
                      ]
                    }
                  },
                  "required": [
                    "total_cost_usd"
                  ],
                  "additionalProperties": {}
                },
                {
                  "type": "null"
                }
              ]
            }
          },
          "required": [
            "request_id"
          ],
          "additionalProperties": {}
        },
        {
          "type": "object",
          "properties": {
            "error": {
              "type": "string",
              "enum": [
                "api_error",
                "configuration_error",
                "execution_error",
                "gateway_rate_limit",
                "invalid_input",
                "rate_limit",
                "timeout",
                "unknown",
                "unknown_tool"
              ]
            },
            "message": {
              "type": "string"
            },
            "statusCode": {
              "type": "number"
            },
            "retryAfter": {
              "type": "string"
            },
            "statusText": {
              "type": "string"
            }
          },
          "required": [
            "error",
            "message"
          ],
          "additionalProperties": {}
        }
      ]
    }
    """#.utf8))
